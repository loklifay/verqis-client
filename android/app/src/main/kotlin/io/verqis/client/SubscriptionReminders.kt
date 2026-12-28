package io.verqis.client

import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.getSystemService
import io.verqis.client.service.notificationsAllowed
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

private const val TAG = "SubscriptionReminders"
private const val STORE_FILE_NAME = "subscriptionReminders"
private const val ACTION_REMIND = "io.verqis.client.action.SUBSCRIPTION_REMINDER"
private const val REMINDER_NOTICE_ID = 1340
private const val REMIND_REQUEST = 11
private const val OPEN_REQUEST = 12

const val SUBSCRIPTION_CHANNEL = "io.verqis.client.notifications.subscriptions"

/** One reminder as Dart worded the schedule. [key] carries the end, so a renewal is reminded again. */
@Serializable
data class StoredReminder(
    val key: String,
    val groupId: String,
    val name: String,
    val expireMillis: Long,
    val atMillis: Long,
    val ended: Boolean
)

@Serializable
data class SubscriptionRemindersDocument(
    val reminders: List<StoredReminder> = emptyList(),
    val shown: List<String> = emptyList()
)

internal data class ReminderPlan(val show: List<StoredReminder>, val shown: List<String>, val nextAt: Long?)

/** The due ones not shown yet, the latest of each group alone, and when to look again. */
internal fun planReminders(document: SubscriptionRemindersDocument, now: Long): ReminderPlan {
    val current = document.reminders.map { it.key }.toSet()
    val shown = document.shown.filter { it in current }.toMutableSet()
    val due = document.reminders.filter { it.atMillis <= now && it.key !in shown }
    shown += due.map { it.key }
    return ReminderPlan(
        show = due.groupBy { it.groupId }.values.map { group -> group.maxBy { it.atMillis } },
        shown = shown.sorted(),
        nextAt = document.reminders.filter { it.atMillis > now }.minOfOrNull { it.atMillis }
    )
}

/** Groups whose notification speaks of an end [reminders] no longer name: renewed, removed or switched off. */
internal fun withdrawnGroups(document: SubscriptionRemindersDocument, reminders: List<StoredReminder>): Set<String> {
    val current = reminders.map { it.key }.toSet()
    return document.reminders.filter { it.key in document.shown }
        .groupBy { it.groupId }
        .filterValues { group -> group.none { it.key in current } }
        .keys
}

/** What each group's notification speaks of, where [reminders] word its name otherwise than it was posted. */
internal fun renamedReminders(document: SubscriptionRemindersDocument, reminders: List<StoredReminder>): List<StoredReminder> {
    val posted = document.reminders.associate { it.key to it.name }
    return reminders.filter { it.key in document.shown }
        .groupBy { it.groupId }.values
        .map { group -> group.maxBy { it.atMillis } }
        .filter { it.name != posted[it.key] }
}

fun subscriptionChannel(context: Context): NotificationChannel = NotificationChannel(
    SUBSCRIPTION_CHANNEL,
    context.localized().getString(R.string.subscriptionReminderChannelName),
    NotificationManager.IMPORTANCE_DEFAULT
).apply { setShowBadge(false) }

/** Kept here and shown by an alarm, so they come with the application closed and after a reboot. */
object SubscriptionReminders {
    private val documents = ProtoStore(
        STORE_FILE_NAME,
        SubscriptionRemindersDocument(),
        SubscriptionRemindersDocument.serializer(),
        TAG
    )

    /** One schedule at a time, in the order they came, so an earlier one sets no alarm over a later. */
    private val applying = Mutex()

    internal var clock: () -> Long = System::currentTimeMillis

    fun init(app: Application) = documents.init(app)

    /**
     * The window's call. Null when they were not written, otherwise the keys of those due that may not be
     * posted, counted as shown: the window shows them. An empty list cancels the alarm.
     */
    suspend fun store(context: Context, reminders: List<StoredReminder>): List<String>? = applied {
        val before = documents.get()
        if (!documents.update { it.copy(reminders = reminders) }) return@applied null
        val notices = context.getSystemService<NotificationManager>()
        withdrawnGroups(before, reminders).forEach { notices?.cancel(it, REMINDER_NOTICE_ID) }
        // Only where it still stands: one swiped away does not come back for a name.
        val standing = notices?.activeNotifications.orEmpty().filter { it.id == REMINDER_NOTICE_ID }.map { it.tag }
        renamedReminders(before, reminders).filter { it.groupId in standing }.forEach { post(context, it, again = true) }
        showDue(context, windowOpen = true)
    }

    suspend fun remind(context: Context) {
        applied { showDue(context, windowOpen = false) }
    }

    private suspend fun <T> applied(work: suspend () -> T): T = applying.withLock { withContext(Dispatchers.IO) { work() } }

    /** Those due that may not be posted stay due until the window is there to take them. */
    private suspend fun showDue(context: Context, windowOpen: Boolean): List<String> {
        val plan = planReminders(documents.get(), clock())
        val allowed = context.notificationsAllowed(SUBSCRIPTION_CHANNEL)
        if (allowed) plan.show.forEach { post(context, it) }
        if (allowed || windowOpen) {
            documents.update { stored ->
                val current = stored.reminders.map { it.key }.toSet()
                stored.copy(shown = plan.shown.filter { it in current })
            }
        }
        schedule(context, plan.nextAt)
        return if (allowed) emptyList() else plan.show.map { it.key }
    }

    private fun schedule(context: Context, at: Long?) {
        val alarms = context.getSystemService<AlarmManager>() ?: return
        val intent = PendingIntent.getBroadcast(
            context,
            REMIND_REQUEST,
            Intent(ACTION_REMIND).setPackage(context.packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        // Inexact and not waking: a reminder may wait for the device to wake on its own.
        if (at == null) alarms.cancel(intent) else alarms.set(AlarmManager.RTC, at, intent)
    }

    private fun post(context: Context, reminder: StoredReminder, again: Boolean = false) {
        val words = context.localized()
        val locale = words.resources.configuration.locales[0]
        val date = DateFormat.getDateInstance(DateFormat.MEDIUM, locale).format(Date(reminder.expireMillis))
        val text = words.getString(
            if (reminder.ended) R.string.subscriptionReminderEnded else R.string.subscriptionReminderEndsSoon,
            reminder.name,
            date
        )
        val builder = Notification.Builder(context, SUBSCRIPTION_CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(text)
            .setAutoCancel(true)
            .setOnlyAlertOnce(again)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    OPEN_REQUEST,
                    context.appLaunchIntent(),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
            )
        context.launcherMarkColor()?.let(builder::setColor)
        context.getSystemService<NotificationManager>()?.notify(reminder.groupId, REMINDER_NOTICE_ID, builder.build())
    }
}

/** The alarm, a reboot that dropped it, an update, and a clock moved under it. */
class SubscriptionReminderReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != ACTION_REMIND && action != Intent.ACTION_TIME_CHANGED && action !in BOOT_RETURN_ACTIONS) return
        actInBackground(context, TAG, action, SubscriptionReminders::remind)
    }
}
