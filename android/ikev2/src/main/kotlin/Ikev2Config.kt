package io.verqis.client.ikev2

import android.net.Ikev2VpnProfile
import android.net.InetAddresses
import android.net.eap.EapSessionConfig
import android.net.ipsec.ike.ChildSaProposal
import android.net.ipsec.ike.IkeDerAsn1DnIdentification
import android.net.ipsec.ike.IkeFqdnIdentification
import android.net.ipsec.ike.IkeIdentification
import android.net.ipsec.ike.IkeIpv4AddrIdentification
import android.net.ipsec.ike.IkeIpv6AddrIdentification
import android.net.ipsec.ike.IkeKeyIdIdentification
import android.net.ipsec.ike.IkeRfc822AddrIdentification
import android.net.ipsec.ike.IkeSaProposal
import android.net.ipsec.ike.IkeSessionParams
import android.net.ipsec.ike.IkeTunnelConnectionParams
import android.net.ipsec.ike.SaProposal
import android.net.ipsec.ike.TunnelModeChildSessionParams
import android.os.Build
import android.system.OsConstants
import androidx.annotation.RequiresApi
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.Inet6Address
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.PrivateKey
import java.security.UnrecoverableKeyException
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.interfaces.RSAKey
import java.util.Base64
import org.json.JSONObject

/** Keys of `ikev2_config_data`, shared with `Ikev2Keys` in Dart. */
internal object Ikev2Keys {
    const val CONFIG_DATA = "ikev2_config_data"
    const val HOST_NAME = "hostName"
    const val MTU = "mtu"
    const val AUTH = "auth"
    const val BUNDLE = "bundle"
    const val BUNDLE_PASSWORD = "bundle_password"
    const val EAP_USER = "eap_user"
    const val EAP_PASSWORD = "eap_password"
    const val PSK = "psk"
    const val LOCAL_ID = "local_id"
    const val REMOTE_ID = "remote_id"
    const val SERVER_CA = "server_ca"
    const val EXCLUDE_LOCAL_ROUTES = "exclude_local_routes"
}

enum class BundleCheck { OK, WRONG_PASSWORD, NOT_RSA, UNREADABLE }

class Ikev2CredentialsException(val check: BundleCheck) : Exception("The client certificate is $check")

internal class ClientCertificate(
    val certificate: X509Certificate,
    val key: PrivateKey,
    val intermediates: List<X509Certificate>,
    val authority: X509Certificate?
)

fun checkBundle(bundle: String, password: String): BundleCheck = try {
    readBundle(bundle, password)
    BundleCheck.OK
} catch (e: Ikev2CredentialsException) {
    e.check
}

/** DER or PEM, in base64 as the config carries it, null for anything else. */
fun readCertificate(base64: String): X509Certificate? = try {
    val bytes = Base64.getMimeDecoder().decode(base64)
    CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(bytes)) as? X509Certificate
} catch (e: IllegalArgumentException) {
    null
} catch (e: CertificateException) {
    null
}

/**
 * The CA is the bundle's self-signed certificate: the original's container puts its own
 * there, and nothing else could vouch for a server it signed for itself.
 */
internal fun readBundle(bundle: String, password: String): ClientCertificate {
    val bytes = try {
        Base64.getMimeDecoder().decode(bundle)
    } catch (e: IllegalArgumentException) {
        throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    }
    val store = try {
        KeyStore.getInstance("PKCS12").apply { load(ByteArrayInputStream(bytes), password.toCharArray()) }
    } catch (e: IOException) {
        val refused = e.cause is UnrecoverableKeyException || e.message?.contains("password", ignoreCase = true) == true
        throw Ikev2CredentialsException(if (refused) BundleCheck.WRONG_PASSWORD else BundleCheck.UNREADABLE)
    } catch (e: GeneralSecurityException) {
        throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    }
    val aliases = store.aliases().toList()
    val alias = aliases.firstOrNull(store::isKeyEntry) ?: throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    val key = try {
        store.getKey(alias, password.toCharArray())
    } catch (e: UnrecoverableKeyException) {
        throw Ikev2CredentialsException(BundleCheck.WRONG_PASSWORD)
    } catch (e: GeneralSecurityException) {
        throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    }
    if (key !is PrivateKey) throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    if (key !is RSAKey) throw Ikev2CredentialsException(BundleCheck.NOT_RSA)
    val chain = store.getCertificateChain(alias).orEmpty().filterIsInstance<X509Certificate>()
    val certificate = chain.firstOrNull() ?: throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
    val others = chain.drop(1) + aliases.filter(store::isCertificateEntry)
        .mapNotNull { store.getCertificate(it) as? X509Certificate }
    val authority = others.firstOrNull { it.subjectX500Principal == it.issuerX500Principal }
    return ClientCertificate(certificate, key, others.filter { it != authority }.distinct(), authority)
}

/**
 * strongSwan's spelling: `@` names a domain, `@@` a mailbox, `@#` a hexadecimal key id.
 * An address is an address, and anything else is a domain.
 */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal fun identityOf(text: String): IkeIdentification = when {
    InetAddresses.isNumericAddress(text) -> when (val address = InetAddresses.parseNumericAddress(text)) {
        is Inet4Address -> IkeIpv4AddrIdentification(address)
        else -> IkeIpv6AddrIdentification(address as Inet6Address)
    }
    text.startsWith("@#") -> IkeKeyIdIdentification(hexBytes(text.substring(2)))
    text.startsWith("@@") -> IkeRfc822AddrIdentification(text.substring(2))
    text.startsWith("@") -> IkeFqdnIdentification(text.substring(1))
    text.contains("@") -> IkeRfc822AddrIdentification(text)
    else -> IkeFqdnIdentification(text)
}

private fun hexBytes(hex: String): ByteArray {
    require(hex.length % 2 == 0) { "A key id needs whole bytes" }
    return ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
class Ikev2Config private constructor(
    private val hostName: String,
    private val auth: Auth,
    private val localId: String?,
    private val remoteId: String?,
    private val serverCa: X509Certificate?,
    private val mtu: Int?,
    private val excludeLocalRoutes: Boolean
) {
    private sealed interface Auth {
        class Certificate(val client: ClientCertificate) : Auth
        class Eap(val userName: String, val password: String) : Auth
        class Psk(val secret: ByteArray) : Auth
    }

    /** Everything Android's IKE library offers, minus Diffie-Hellman groups below 2048 bits. */
    private val aesLengths = intArrayOf(SaProposal.KEY_LEN_AES_256, SaProposal.KEY_LEN_AES_192, SaProposal.KEY_LEN_AES_128)
    private val integrity = intArrayOf(
        SaProposal.INTEGRITY_ALGORITHM_HMAC_SHA2_512_256,
        SaProposal.INTEGRITY_ALGORITHM_HMAC_SHA2_384_192,
        SaProposal.INTEGRITY_ALGORITHM_HMAC_SHA2_256_128,
        SaProposal.INTEGRITY_ALGORITHM_AES_XCBC_96,
        SaProposal.INTEGRITY_ALGORITHM_HMAC_SHA1_96
    )
    private val prfs = intArrayOf(
        SaProposal.PSEUDORANDOM_FUNCTION_SHA2_512,
        SaProposal.PSEUDORANDOM_FUNCTION_SHA2_384,
        SaProposal.PSEUDORANDOM_FUNCTION_SHA2_256,
        SaProposal.PSEUDORANDOM_FUNCTION_AES128_XCBC,
        SaProposal.PSEUDORANDOM_FUNCTION_HMAC_SHA1
    )
    private val dhGroups = intArrayOf(
        SaProposal.DH_GROUP_CURVE_25519,
        SaProposal.DH_GROUP_4096_BIT_MODP,
        SaProposal.DH_GROUP_3072_BIT_MODP,
        SaProposal.DH_GROUP_2048_BIT_MODP
    )

    private val authority: X509Certificate?
        get() = serverCa ?: (auth as? Auth.Certificate)?.client?.authority

    /**
     * Without a server identity, a pinned CA vouches for whoever answers. The original's names
     * its server by address however the config spells the host.
     */
    fun profile(): Ikev2VpnProfile {
        val ike = IkeSessionParams.Builder()
            .setServerHostname(hostName)
            .setLocalIdentification(localIdentity())
            .setRemoteIdentification(identityOf(remoteId ?: hostName))
            .apply { authenticate(this) }
            .addIkeSaProposal(normalIkeProposal())
            .addIkeSaProposal(aeadIkeProposal())
            .addIkeOption(IkeSessionParams.IKE_OPTION_MOBIKE)
            .apply {
                if (remoteId == null && authority != null) addIkeOption(IkeSessionParams.IKE_OPTION_ACCEPT_ANY_REMOTE_ID)
            }
            .build()
        val child = TunnelModeChildSessionParams.Builder()
            .addChildSaProposal(normalChildProposal())
            .addChildSaProposal(aeadChildProposal())
            .addInternalAddressRequest(OsConstants.AF_INET)
            .addInternalAddressRequest(OsConstants.AF_INET6)
            .addInternalDnsServerRequest(OsConstants.AF_INET)
            .addInternalDnsServerRequest(OsConstants.AF_INET6)
            .build()
        return Ikev2VpnProfile.Builder(IkeTunnelConnectionParams(ike, child))
            .setBypassable(false)
            .setMetered(false)
            .setLocalRoutesExcluded(excludeLocalRoutes)
            .apply { mtu?.let(::setMaxMtu) }
            .build()
    }

    private fun localIdentity(): IkeIdentification {
        localId?.let { return identityOf(it) }
        return when (auth) {
            is Auth.Certificate -> IkeDerAsn1DnIdentification(auth.client.certificate.subjectX500Principal)
            is Auth.Eap -> identityOf(auth.userName)
            is Auth.Psk -> throw IllegalArgumentException("A shared key needs an identity of its own")
        }
    }

    private fun authenticate(builder: IkeSessionParams.Builder) {
        when (auth) {
            is Auth.Certificate -> builder.setAuthDigitalSignature(
                authority,
                auth.client.certificate,
                auth.client.intermediates,
                auth.client.key
            )

            is Auth.Eap -> builder.setAuthEap(
                serverCa,
                EapSessionConfig.Builder()
                    .setEapIdentity(auth.userName.toByteArray())
                    .setEapMsChapV2Config(auth.userName, auth.password)
                    .build()
            )

            is Auth.Psk -> builder.setAuthPsk(auth.secret)
        }
    }

    private fun normalIkeProposal(): IkeSaProposal = IkeSaProposal.Builder().apply {
        aesLengths.forEach { addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_AES_CBC, it) }
        integrity.forEach(::addIntegrityAlgorithm)
        prfs.forEach(::addPseudorandomFunction)
        dhGroups.forEach(::addDhGroup)
    }.build()

    private fun aeadIkeProposal(): IkeSaProposal = IkeSaProposal.Builder().apply {
        addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_CHACHA20_POLY1305, SaProposal.KEY_LEN_UNUSED)
        aesLengths.forEach { addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_AES_GCM_16, it) }
        prfs.forEach(::addPseudorandomFunction)
        dhGroups.forEach(::addDhGroup)
    }.build()

    private fun normalChildProposal(): ChildSaProposal = ChildSaProposal.Builder().apply {
        aesLengths.forEach { addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_AES_CBC, it) }
        integrity.forEach(::addIntegrityAlgorithm)
    }.build()

    private fun aeadChildProposal(): ChildSaProposal = ChildSaProposal.Builder().apply {
        addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_CHACHA20_POLY1305, SaProposal.KEY_LEN_UNUSED)
        aesLengths.forEach { addEncryptionAlgorithm(SaProposal.ENCRYPTION_ALGORITHM_AES_GCM_16, it) }
    }.build()

    companion object {
        /** Throws [Ikev2CredentialsException] for a bundle that will not open. */
        fun of(config: JSONObject): Ikev2Config {
            val data = config.getJSONObject(Ikev2Keys.CONFIG_DATA)
            val auth = when (val name = data.optString(Ikev2Keys.AUTH)) {
                "certificate" -> Auth.Certificate(
                    readBundle(data.getString(Ikev2Keys.BUNDLE), data.optString(Ikev2Keys.BUNDLE_PASSWORD))
                )

                "eap" -> Auth.Eap(data.getString(Ikev2Keys.EAP_USER), data.getString(Ikev2Keys.EAP_PASSWORD))
                "psk" -> Auth.Psk(data.getString(Ikev2Keys.PSK).toByteArray())
                else -> throw IllegalArgumentException("Unknown IKEv2 authentication: $name")
            }
            return Ikev2Config(
                hostName = data.getString(Ikev2Keys.HOST_NAME),
                auth = auth,
                localId = data.optString(Ikev2Keys.LOCAL_ID).ifEmpty { null },
                remoteId = data.optString(Ikev2Keys.REMOTE_ID).ifEmpty { null },
                serverCa = data.optString(Ikev2Keys.SERVER_CA).ifEmpty { null }?.let {
                    readCertificate(it) ?: throw Ikev2CredentialsException(BundleCheck.UNREADABLE)
                },
                mtu = data.optString(Ikev2Keys.MTU).toIntOrNull(),
                excludeLocalRoutes = data.optBoolean(Ikev2Keys.EXCLUDE_LOCAL_ROUTES, false)
            )
        }
    }
}
