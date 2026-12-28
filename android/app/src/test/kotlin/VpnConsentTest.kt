import android.app.AppOpsManager
import android.content.Context
import android.os.Process
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.startConsented
import io.verqis.client.vpnConsentGiven
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class VpnConsentTest {

    private val context: Context = RuntimeEnvironment.getApplication()

    private fun consent(mode: Int) {
        shadowOf(context.getSystemService(AppOpsManager::class.java)).setMode(
            "android:activate_vpn",
            Process.myUid(),
            context.packageName,
            mode
        )
    }

    @Test
    fun `a consent the person gave is read as given`() {
        consent(AppOpsManager.MODE_ALLOWED)

        assertTrue(vpnConsentGiven(context))
    }

    @Test
    fun `a consent never given is read as missing`() {
        consent(AppOpsManager.MODE_IGNORED)

        assertFalse(vpnConsentGiven(context))
    }

    @Test
    fun `a saved proxy is started without the consent it never uses`() {
        consent(AppOpsManager.MODE_IGNORED)

        assertTrue(startConsented(context, TunnelStateDocument(proxy = true)))
        assertFalse(startConsented(context, TunnelStateDocument(proxy = false)))
    }
}
