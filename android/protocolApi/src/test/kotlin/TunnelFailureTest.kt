package io.verqis.client.protocol

import android.system.ErrnoException
import android.system.OsConstants
import io.verqis.client.util.EngineLoadException
import io.verqis.client.util.Subnet
import java.io.FileNotFoundException
import java.io.IOException
import java.net.UnknownHostException
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class TunnelFailureTest {

    @Test
    fun `a bare tunnel error is staged, a fault of the code apart, and any other code is not`() {
        for ((failure, stage) in listOf(
            RaiseException("no interface") to FailureStage.ENGINE,
            EngineLoadException("no library", IllegalStateException("inner")) to FailureStage.ENGINE,
            FileNotFoundException("no file") to FailureStage.ENGINE,
            IllegalStateException("a bug") to FailureStage.PANIC,
            BadConfigException("bad") to null,
            UnknownHostException("no host") to null,
            PortBusyException("busy") to null,
            CodedException(ErrorCode.HANDSHAKE_TIMEOUT) to null,
        )) {
            assertEquals(failure.toString(), stage, FailureStage.ofRaise(failure))
        }
    }

    @Test
    fun `the system error number is found under the failure, and only a number`() {
        val refused = ErrnoException("establish", OsConstants.EACCES)
        val failure = RaiseException("no interface", IOException("wrapped", refused))

        assertEquals(OsConstants.EACCES, systemErrorOf(failure))
        assertNull(systemErrorOf(RaiseException("no interface", IOException("plain"))))
        assertNull(systemErrorOf(null))
    }

    @Test
    fun `a coded failure without a message carries its code as the message`() {
        val failure = CodedException(ErrorCode.IKE_REFUSED)

        assertEquals("ike_refused", failure.message)
        assertEquals(ErrorCode.IKE_REFUSED, ErrorCode.of(failure))
    }

    @Test
    fun `each kind of failure maps to its code`() {
        val cause = IllegalStateException("inner")
        for ((failure, code) in listOf(
            CodedException(ErrorCode.HANDSHAKE_TIMEOUT, "late") to ErrorCode.HANDSHAKE_TIMEOUT,
            PortBusyException("busy") to ErrorCode.PORT_UNAVAILABLE,
            BadConfigException("bad", cause) to ErrorCode.INVALID_CONFIG,
            JSONException("no key") to ErrorCode.INVALID_CONFIG,
            RaiseException("no interface") to ErrorCode.TUNNEL_ERROR,
            SessionException("no config kept") to ErrorCode.TUNNEL_ERROR,
            IllegalArgumentException("bad argument") to ErrorCode.TUNNEL_ERROR,
            NumberFormatException("not a number") to ErrorCode.TUNNEL_ERROR,
            EngineLoadException("no library", cause) to ErrorCode.TUNNEL_ERROR,
            UnknownHostException("no host") to ErrorCode.SERVER_UNRESOLVED,
            FileNotFoundException("no file") to ErrorCode.TUNNEL_ERROR,
        )) {
            assertEquals(failure.toString(), code, ErrorCode.of(failure))
        }
    }

    @Test
    fun `the message of a failure never becomes its code`() {
        assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(RaiseException("invalid_config")))
    }

    @Test
    fun `the codes are the strings Dart compares`() {
        assertEquals(
            listOf(
                "tunnel_error", "handshake_timeout", "permission_denied", "invalid_config", "already_running",
                "service_unavailable", "pause_unavailable", "engine_stopped", "port_unavailable",
                "system_tunnel_unavailable", "ike_refused", "ike_credentials", "server_unresolved",
                "log_not_cleared", "request_too_large"
            ),
            ErrorCode.entries.map { it.wire }
        )
    }

    @Test
    fun `a value that parses passes the bridge as it is`() {
        assertEquals(Subnet.parse("10.0.0.0/8"), parsedField("splitTunnelSites") { Subnet.parse("10.0.0.0/8") })
    }

    @Test
    fun `an unreadable value becomes a bad config naming the field`() {
        for (parse in listOf<() -> Any>(
            { Subnet.parse("10.0.0.0/abc") },
            { Subnet.parse("10.0.0.0/33") },
            { "1x".toInt() },
            { throw UnknownHostException("no host") },
        )) {
            try {
                parsedField("allowed_ips", parse)
                fail("parsed")
            } catch (e: BadConfigException) {
                assertTrue(e.message.orEmpty().contains("allowed_ips"))
                assertTrue(e.cause is IllegalArgumentException || e.cause is UnknownHostException)
                assertEquals(ErrorCode.INVALID_CONFIG, ErrorCode.of(e))
            }
        }
    }

    @Test
    fun `any other failure passes the bridge untouched`() {
        val missing = FileNotFoundException("no file")
        try {
            parsedField("allowed_ips") { throw missing }
            fail("parsed")
        } catch (e: FileNotFoundException) {
            assertSame(missing, e)
            assertEquals(ErrorCode.TUNNEL_ERROR, ErrorCode.of(e))
        }
    }
}
