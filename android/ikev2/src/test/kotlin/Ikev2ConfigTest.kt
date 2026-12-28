import android.net.ipsec.ike.IkeFqdnIdentification
import android.net.ipsec.ike.IkeIpv4AddrIdentification
import android.net.ipsec.ike.IkeKeyIdIdentification
import android.net.ipsec.ike.IkeRfc822AddrIdentification
import io.verqis.client.ikev2.BundleCheck
import io.verqis.client.ikev2.Ikev2Config
import io.verqis.client.ikev2.checkBundle
import io.verqis.client.ikev2.identityOf
import io.verqis.client.ikev2.readCertificate
import java.util.Base64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.json.JSONObject
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * The bundles are made by `keytool`, which the host JVM opens. Android's own PKCS#12 reader is
 * checked on a device.
 */
@RunWith(RobolectricTestRunner::class)
class Ikev2ConfigTest {

    private fun resource(name: String): ByteArray =
        checkNotNull(javaClass.classLoader?.getResourceAsStream(name)) { "No $name" }.use { it.readBytes() }

    private fun base64(name: String): String = Base64.getEncoder().encodeToString(resource(name))

    @Test
    fun `a bundle opens with its password and says which way it does not`() {
        assertEquals(BundleCheck.OK, checkBundle(base64("rsa.p12"), "secret"))
        assertEquals(BundleCheck.WRONG_PASSWORD, checkBundle(base64("rsa.p12"), "guess"))
        assertEquals(BundleCheck.NOT_RSA, checkBundle(base64("ec.p12"), "secret"))
        assertEquals(BundleCheck.UNREADABLE, checkBundle(Base64.getEncoder().encodeToString(ByteArray(16)), ""))
        assertEquals(BundleCheck.UNREADABLE, checkBundle("not base64 at all", ""))
    }

    @Test
    fun `a server certificate is read as PEM or DER and nothing else`() {
        val pem = resource("ca.pem").decodeToString()
        val der = pem.lines().filter { !it.startsWith("-----") }.joinToString("")

        assertNotNull(readCertificate(der))
        assertNotNull(readCertificate(Base64.getEncoder().encodeToString(pem.encodeToByteArray())))
        assertNull(readCertificate(Base64.getEncoder().encodeToString(ByteArray(8))))
    }

    private fun session(data: Map<String, Any>) = JSONObject().put("ikev2_config_data", JSONObject(data))

    @Test
    fun `a profile names the server it was given and pins what the bundle carries`() {
        val profile = Ikev2Config.of(
            session(
                mapOf(
                    "hostName" to "vpn.example.com",
                    "auth" to "certificate",
                    "bundle" to base64("rsa.p12"),
                    "bundle_password" to "secret"
                )
            )
        ).profile()

        assertEquals("vpn.example.com", profile.serverAddr)
        assertNotNull(profile.ikeTunnelConnectionParams)
    }

    @Test
    fun `a shared key with no identity of its own is refused`() {
        val config = Ikev2Config.of(session(mapOf("hostName" to "203.0.113.5", "auth" to "psk", "psk" to "shared")))

        assertThrows(IllegalArgumentException::class.java) { config.profile() }
    }

    @Test
    fun `an identity is spelled as strongSwan spells it`() {
        assertTrue(identityOf("203.0.113.5") is IkeIpv4AddrIdentification)
        assertEquals("vpn.example.com", (identityOf("@vpn.example.com") as IkeFqdnIdentification).fqdn)
        assertEquals("vpn.example.com", (identityOf("vpn.example.com") as IkeFqdnIdentification).fqdn)
        assertEquals(
            "phone@example.com",
            (identityOf("phone@example.com") as IkeRfc822AddrIdentification).rfc822Name
        )
        assertEquals(
            "phone@example.com",
            (identityOf("@@phone@example.com") as IkeRfc822AddrIdentification).rfc822Name
        )
        assertEquals(
            listOf<Byte>(0x0a, 0x0b),
            (identityOf("@#0a0b") as IkeKeyIdIdentification).keyId.toList()
        )
    }
}
