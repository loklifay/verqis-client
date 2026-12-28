package io.verqis.client

import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.RelativeSizeSpan
import android.widget.TextView
import androidx.annotation.StringRes
import androidx.lifecycle.lifecycleScope
import io.verqis.client.service.consentDialogTheme
import io.verqis.client.service.stateLabel
import io.verqis.client.util.Log
import kotlinx.coroutines.launch

private const val TAG = "ExternalControlPlugin"
private const val TITLE_PADDING_DP = 24
private const val CALLER_SCALE = 0.75f

/**
 * The returned bundle carries the secret, so nobody copies it by hand. A new secret breaks every
 * saved bundle, as it breaks every script.
 */
class ExternalControlPluginActivity : LocalizedDialogActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        val caller = callingPackage
        if (caller == null) {
            Log.w(TAG, "Not opened for a result, so nobody to hand the secret to is known")
            finish()
            return
        }
        val callerLabel = recipientOf(labelOf(caller), caller)
        lifecycleScope.launch {
            val settings = ExternalControlStore.get()
            if (!settings.enabled || settings.secret.isEmpty()) {
                Log.w(TAG, "External control is off, nothing to configure")
                showDialog(
                    builder()
                        .setTitle(R.string.pluginOffTitle)
                        .setMessage(R.string.pluginOffMessage)
                        .setPositiveButton(R.string.ok, null)
                )
                return@launch
            }
            if (intent.action == LOCALE_ACTION_EDIT_CONDITION) {
                chooseCondition(settings.secret, callerLabel)
            } else {
                chooseCommand(settings.secret, callerLabel)
            }
        }
    }

    private fun chooseCommand(secret: String, caller: String) {
        val choices = listOf(
            ACTION_EXTERNAL_CONNECT to getString(R.string.connect),
            ACTION_EXTERNAL_DISCONNECT to getString(R.string.disconnect),
            ACTION_EXTERNAL_TOGGLE to getString(R.string.pluginToggle)
        )
        showDialog(
            builder()
                .setCustomTitle(titleOf(R.string.pluginActionTitle, caller))
                .setItems(choices.map { it.second }.toTypedArray()) { _, index ->
                    val (action, blurb) = choices[index]
                    finishWith(
                        Bundle().apply {
                            putString(PLUGIN_KEY_ACTION, action)
                            putString(EXTRA_SECRET, secret)
                        },
                        blurb,
                        returnsResult = true
                    )
                }
        )
    }

    private fun chooseCondition(secret: String, caller: String) {
        val choices = ExternalCondition.entries.map { it to stateLabel(this, it.state) }
        showDialog(
            builder()
                .setCustomTitle(titleOf(R.string.pluginConditionTitle, caller))
                .setItems(choices.map { it.second }.toTypedArray()) { _, index ->
                    val (condition, blurb) = choices[index]
                    finishWith(
                        Bundle().apply {
                            putString(EXTRA_STATE, condition.wireName)
                            putString(EXTRA_SECRET, secret)
                        },
                        blurb
                    )
                }
        )
    }

    private fun finishWith(bundle: Bundle, blurb: String, returnsResult: Boolean = false) {
        val result = Intent()
            .putExtra(LOCALE_EXTRA_BUNDLE, bundle)
            .putExtra(LOCALE_EXTRA_BLURB, blurb)
        val capabilities = intent.getIntExtra(TASKER_EXTRA_HOST_CAPABILITIES, 0)
        if (returnsResult && capabilities and TASKER_CAPABILITY_RELEVANT_VARIABLES != 0) {
            val variable = listOf(
                PLUGIN_VARIABLE_RESULT,
                getString(R.string.pluginResultLabel),
                getString(R.string.pluginResultDescription)
            ).joinToString("\n")
            result.putExtra(TASKER_EXTRA_RELEVANT_VARIABLES, arrayOf(variable))
        }
        setResult(RESULT_OK, result)
        finish()
    }

    private fun builder() = AlertDialog.Builder(this, consentDialogTheme(this))

    /** Whoever opened this gets the secret, so the person sees who that is before choosing. */
    private fun titleOf(@StringRes title: Int, caller: String): TextView {
        val text = SpannableStringBuilder(getString(title)).append('\n')
        val note = text.length
        text.append(getString(R.string.pluginCaller)).append('\n').append(caller)
        text.setSpan(RelativeSizeSpan(CALLER_SCALE), note, text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        val padding = (TITLE_PADDING_DP * resources.displayMetrics.density).toInt()
        return TextView(builder().context).apply {
            setTextAppearance(android.R.style.TextAppearance_DeviceDefault_DialogWindowTitle)
            setPadding(padding, padding, padding, 0)
            this.text = text
        }
    }

    /** The package name stands in for a caller this app cannot see. */
    private fun labelOf(packageName: String): String = try {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getApplicationInfo(packageName, 0)
        }
        packageManager.getApplicationLabel(info).toString()
    } catch (e: PackageManager.NameNotFoundException) {
        Log.d(TAG, "The caller's label is not visible: ${e.message}")
        packageName
    }
}
