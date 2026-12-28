package io.verqis.client

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.ContextWrapper
import android.os.Looper
import io.verqis.client.flutter.Call
import io.verqis.client.service.waitUntil
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

internal class SubscriptionRemindersTest {

    private fun reminder(key: String, groupId: String, at: Long) =
        StoredReminder(key, groupId, "Provider", expireMillis = 1_000, atMillis = at, ended = false)

    @Test
    fun `a due reminder is shown once and the next one wakes the alarm`() {
        val week = reminder("g|week", "g", at = 100)
        val day = reminder("g|day", "g", at = 500)
        val document = SubscriptionRemindersDocument(reminders = listOf(week, day))

        val first = planReminders(document, now = 200)
        assertEquals(listOf(week), first.show)
        assertEquals(listOf("g|week"), first.shown)
        assertEquals(500L, first.nextAt)

        val again = planReminders(document.copy(shown = first.shown), now = 300)
        assertEquals(emptyList<StoredReminder>(), again.show)
    }

    @Test
    fun `a device asleep through two stages hears the latest alone`() {
        val week = reminder("g|week", "g", at = 100)
        val day = reminder("g|day", "g", at = 500)
        val other = reminder("h|day", "h", at = 400)

        val plan = planReminders(SubscriptionRemindersDocument(reminders = listOf(week, day, other)), now = 600)

        assertEquals(setOf(day, other), plan.show.toSet())
        assertEquals(listOf("g|day", "g|week", "h|day"), plan.shown)
        assertNull(plan.nextAt)
    }

    @Test
    fun `what is no longer scheduled is forgotten as shown`() {
        val day = reminder("g|day", "g", at = 500)

        val plan = planReminders(
            SubscriptionRemindersDocument(reminders = listOf(day), shown = listOf("gone|week")),
            now = 200
        )

        assertEquals(emptyList<String>(), plan.shown)
        assertEquals(500L, plan.nextAt)
    }

    @Test
    fun `a notification is withdrawn once nothing shown of its group is scheduled`() {
        val week = reminder("g|week", "g", at = 100)
        val day = reminder("g|day", "g", at = 500)
        val other = reminder("h|day", "h", at = 400)
        val document = SubscriptionRemindersDocument(listOf(week, day, other), shown = listOf("g|week", "g|day"))

        assertEquals(emptySet<String>(), withdrawnGroups(document, listOf(day)))
        assertEquals(setOf("g"), withdrawnGroups(document, listOf(reminder("g|renewed", "g", at = 900))))
        assertEquals(setOf("g"), withdrawnGroups(document, emptyList()))
    }
}

@RunWith(RobolectricTestRunner::class)
internal class SubscriptionRemindersStoreTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private val notices get() = shadowOf(app.getSystemService(NotificationManager::class.java))
    private val alarms get() = shadowOf(app.getSystemService(AlarmManager::class.java))

    /** Notes the thread each system service is asked for on. */
    private class Watched(base: Context) : ContextWrapper(base) {
        val onMain = CopyOnWriteArrayList<Boolean>()

        override fun getSystemService(name: String): Any? {
            onMain += Looper.myLooper() == Looper.getMainLooper()
            return super.getSystemService(name)
        }
    }

    private fun reminder(groupId: String, at: Long) =
        StoredReminder("$groupId|$at", groupId, "Provider", expireMillis = at + 1_000, atMillis = at, ended = false)

    private fun stored(context: Context, vararg reminders: StoredReminder) = Call { SubscriptionReminders.store(context, reminders.toList()) }

    private val later = System.currentTimeMillis() + 60 * 60 * 1000L
    private val clock = SubscriptionReminders.clock

    @Before
    fun allowNotifications() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        SubscriptionReminders.init(app)
    }

    @After
    fun restoreClock() {
        SubscriptionReminders.clock = clock
    }

    @Test
    fun `due reminders are posted and the next alarm set off the main thread`() {
        val context = Watched(app)

        val written = stored(context, reminder("a", 1), reminder("b", 2), reminder("a", later)).also { call -> waitUntil("the reminders") { call.done } }

        assertEquals(emptyList<String>(), written.value)
        assertEquals(2, notices.size())
        assertEquals(later, alarms.peekNextScheduledAlarm()?.triggerAtMs)
        assertTrue(context.onMain.isNotEmpty())
        assertFalse(true in context.onMain)
    }

    @Test
    fun `of schedules stored at once the last one keeps the alarm`() {
        val calls = (1L..10L).map { stored(app, reminder("a", later + it)) }
        val last = stored(app, reminder("a", later + 99))
        waitUntil("every schedule") { last.done && calls.all { it.done } }

        assertEquals(listOf(later + 99), alarms.scheduledAlarms.map { it.triggerAtMs })
    }

    @Test
    fun `a stage missed with notifications off goes to the window once`() {
        shadowOf(app).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val due = arrayOf(reminder("a", 1), reminder("a", 2))

        val first = stored(app, *due).also { call -> waitUntil("the first schedule") { call.done } }
        val again = stored(app, *due).also { call -> waitUntil("the second schedule") { call.done } }

        assertEquals(listOf("a|2"), first.value)
        assertEquals(emptyList<String>(), again.value)
        assertEquals(0, notices.size())
    }

    @Test
    fun `an alarm nobody could be notified by leaves its stage due`() {
        shadowOf(app).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val set = stored(app, reminder("a", later))
        waitUntil("the schedule") { set.done }
        SubscriptionReminders.clock = { later }
        val alarm = Call { SubscriptionReminders.remind(app) }
        waitUntil("the alarm") { alarm.done }

        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val next = Call { SubscriptionReminders.remind(app) }
        waitUntil("the next alarm") { next.done }

        assertEquals(1, notices.size())
    }

    @Test
    fun `a renewal withdraws the notification of the former end`() {
        val shown = stored(app, reminder("a", 1))
        waitUntil("the reminder") { shown.done }
        assertEquals(1, notices.size())

        val renewed = stored(app, reminder("a", later))
        waitUntil("the renewal") { renewed.done }

        assertEquals(0, notices.size())
    }

    private fun titles() = notices.allNotifications.map { it.extras.getString(Notification.EXTRA_TITLE).orEmpty() }

    @Test
    fun `a name covered after the reminder was posted leaves its notification quietly`() {
        val due = reminder("a", 1)
        val shown = stored(app, due)
        waitUntil("the reminder") { shown.done }
        assertTrue(titles().single().contains("Provider"))

        val covered = stored(app, due.copy(name = "••••"))
        waitUntil("the covered name") { covered.done }

        assertTrue(titles().single().contains("••••"))
        assertFalse(titles().single().contains("Provider"))
        assertTrue(notices.allNotifications.single().flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
    }

    @Test
    fun `a notification swiped away does not come back with another name`() {
        val due = reminder("a", 1)
        val shown = stored(app, due)
        waitUntil("the reminder") { shown.done }
        app.getSystemService(NotificationManager::class.java).cancelAll()

        val covered = stored(app, due.copy(name = "••••"))
        waitUntil("the covered name") { covered.done }

        assertEquals(0, notices.size())
    }

    @Test
    fun `an empty schedule cancels the alarm`() {
        val set = stored(app, reminder("a", later))
        waitUntil("the schedule") { set.done }

        val cleared = stored(app)
        waitUntil("the empty one") { cleared.done }

        assertTrue(alarms.scheduledAlarms.isEmpty())
    }
}
