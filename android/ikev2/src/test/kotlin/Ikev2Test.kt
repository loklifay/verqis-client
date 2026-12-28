import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnManager
import io.verqis.client.ikev2.provisionIkev2Profile
import java.util.Base64
import io.verqis.client.protocol.CodedException
import io.verqis.client.protocol.ErrorCode
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowVpnManager

@RunWith(RobolectricTestRunner::class)
class Ikev2Test {

    private val context: Context = RuntimeEnvironment.getApplication()

    private fun session(): JSONObject {
        val bundle = checkNotNull(javaClass.classLoader?.getResourceAsStream("rsa.p12")).use { it.readBytes() }
        return JSONObject().put(
            "ikev2_config_data",
            JSONObject(
                mapOf(
                    "hostName" to "vpn.example.com",
                    "auth" to "certificate",
                    "bundle" to Base64.getEncoder().encodeToString(bundle),
                    "bundle_password" to "secret"
                )
            )
        )
    }

    private fun ipsec(present: Boolean) {
        shadowOf(context.packageManager).setSystemFeature(PackageManager.FEATURE_IPSEC_TUNNELS, present)
    }

    @After
    fun reset() = ShadowVpnManager.reset()

    @Test
    fun `a profile the person already allowed needs no consent`() {
        ipsec(true)

        assertNull(provisionIkev2Profile(context, session()))
    }

    @Test
    fun `a profile not yet allowed hands back the system dialog`() {
        ipsec(true)
        val dialog = Intent("consent")
        Shadow.extract<ShadowVpnManager>(context.getSystemService(VpnManager::class.java))
            .setProvisionVpnProfileResult(dialog)

        assertSame(dialog, provisionIkev2Profile(context, session()))
    }

    @Test
    fun `a phone without IPsec tunnels refuses before provisioning`() {
        ipsec(false)

        val error = assertThrows(CodedException::class.java) { provisionIkev2Profile(context, session()) }
        assertEquals(ErrorCode.SYSTEM_TUNNEL_UNAVAILABLE, error.code)
    }
}
