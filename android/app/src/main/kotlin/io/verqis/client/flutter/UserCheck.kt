package io.verqis.client.flutter

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import io.verqis.client.flutter.pigeon.UserCheckMessage
import io.verqis.client.util.Log
import kotlinx.coroutines.CompletableDeferred

private const val TAG = "UserCheck"
private const val CREDENTIAL_REQUEST = 4207

/** Asks the system who is at the device: a fingerprint, a face or the code of the screen lock. */
internal class UserCheck {

    /** The answer the window is waiting for, one at a time. */
    private var asked: CompletableDeferred<UserCheckMessage>? = null
    private var prompt: CancellationSignal? = null

    fun supported(context: Context): Boolean = keyguard(context).isDeviceSecure

    suspend fun ask(activity: Activity, reason: String): UserCheckMessage {
        if (!supported(activity)) return UserCheckMessage.UNAVAILABLE
        asked?.let { return it.await() }
        val answer = CompletableDeferred<UserCheckMessage>()
        asked = answer
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) prompt(activity, reason) else credential(activity, reason)
            answer.await()
        } finally {
            if (asked === answer) asked = null
            prompt = null
        }
    }

    /** The window is gone, and the question with it. */
    fun abandon() {
        prompt?.cancel()
        settle(UserCheckMessage.REFUSED)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != CREDENTIAL_REQUEST) return false
        settle(if (resultCode == Activity.RESULT_OK) UserCheckMessage.CONFIRMED else UserCheckMessage.REFUSED)
        return true
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun prompt(activity: Activity, reason: String) {
        val signal = CancellationSignal()
        prompt = signal
        BiometricPrompt.Builder(activity)
            .setTitle(reason)
            .setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL)
            .build()
            .authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) =
                    settle(UserCheckMessage.CONFIRMED)

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    Log.i(TAG, "The check ended with $errorCode")
                    settle(UserCheckMessage.REFUSED)
                }
            })
    }

    /** Before Android 11 the platform prompt takes no device code, while the lock's own window takes both. */
    private fun credential(activity: Activity, reason: String) {
        @Suppress("DEPRECATION")
        val intent = keyguard(activity).createConfirmDeviceCredentialIntent(reason, null)
        if (intent == null) {
            settle(UserCheckMessage.UNAVAILABLE)
            return
        }
        activity.startActivityForResult(intent, CREDENTIAL_REQUEST)
    }

    private fun settle(answer: UserCheckMessage) {
        asked?.complete(answer)
    }

    private fun keyguard(context: Context) = context.getSystemService(KeyguardManager::class.java)
}
