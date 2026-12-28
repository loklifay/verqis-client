import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.NetworkRequest
import android.net.VpnManager
import android.net.VpnProfileState
import android.net.VpnService
import android.os.Looper
import io.verqis.client.ikev2.Ikev2
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.SessionState
import io.verqis.client.protocol.SystemInterfaceBuilder
import io.verqis.client.protocol.TunnelState
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowConnectivityManager
import org.robolectric.shadows.ShadowVpnManager

/** A system whose start can deliver an event before the caller has the key it returns. */
@Implements(VpnManager::class)
class StartingVpnManager : ShadowVpnManager() {

    @Implementation
    override fun startProvisionedVpnProfileSession(): String {
        val key = super.startProvisionedVpnProfileSession()
        duringStart?.invoke(key)
        return key
    }

    companion object {
        var duringStart: ((String) -> Unit)? = null
    }
}

/** A system that turns the first [refusals] callbacks down, as one over its per-app limit does. */
@Implements(ConnectivityManager::class)
class RefusingCallbacks : ShadowConnectivityManager() {

    @Implementation
    override fun registerNetworkCallback(request: NetworkRequest, callback: NetworkCallback) {
        if (refusals > 0) {
            refusals--
            throw RuntimeException("Too many requests")
        }
        super.registerNetworkCallback(request, callback)
    }

    companion object {
        var refusals = 0
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(shadows = [StartingVpnManager::class, RefusingCallbacks::class])
class Ikev2SessionTest {

    private val context: Context = RuntimeEnvironment.getApplication()
    private val vpn: VpnManager = checkNotNull(context.getSystemService(VpnManager::class.java))
    private val connectivity: ConnectivityManager = checkNotNull(context.getSystemService(ConnectivityManager::class.java))
    private val state = SessionState()
    private val errors = mutableListOf<ErrorCode>()
    private val engine = Ikev2()

    @Before
    fun setUp() {
        engine.initialize(context, state) { errors += it.code }
    }

    @After
    fun reset() {
        ShadowVpnManager.reset()
        StartingVpnManager.duringStart = null
        RefusingCallbacks.refusals = 0
    }

    private fun waitFor(duration: Duration) = shadowOf(Looper.getMainLooper()).idleFor(duration)

    private fun start() {
        state.set(TunnelState.CONNECTING)
        CoroutineScope(Dispatchers.Main).launch {
            engine.startTunnel(JSONObject(), SystemInterfaceBuilder(VpnService().Builder())) { true }
        }
        waitFor(Duration.ofSeconds(1))
    }

    private fun currentKey(): String = checkNotNull(vpn.provisionedVpnProfileState?.sessionId)

    /** A session that ran and was stopped, whose key events may still name. */
    private fun earlierSession(): String {
        start()
        val key = currentKey()
        engine.stop()
        return key
    }

    private fun event(key: String, category: String): Intent = Intent(VpnManager.ACTION_VPN_MANAGER_EVENT)
        .addCategory(category)
        .putExtra(VpnManager.EXTRA_SESSION_KEY, key)

    private fun fatal(key: String): Intent = event(key, VpnManager.CATEGORY_EVENT_IKE_ERROR)
        .putExtra(VpnManager.EXTRA_ERROR_CLASS, VpnManager.ERROR_CLASS_NOT_RECOVERABLE)

    private fun turnedOff(key: String): Intent = event(key, VpnManager.CATEGORY_EVENT_DEACTIVATED_BY_USER)

    @Test
    fun `late events of an earlier session leave the current one alone`() {
        val earlier = earlierSession()
        start()
        assertEquals(TunnelState.CONNECTED, state.value)

        engine.onSystemEvent(turnedOff(earlier))
        engine.onSystemEvent(fatal(earlier))
        waitFor(Duration.ofSeconds(1))

        assertEquals(TunnelState.CONNECTED, state.value)
        assertEquals(emptyList<ErrorCode>(), errors)
        assertEquals(VpnProfileState.STATE_CONNECTED, vpn.provisionedVpnProfileState?.state)

        engine.onSystemEvent(fatal(currentKey()))

        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(listOf(ErrorCode.IKE_REFUSED), errors)
    }

    @Test
    fun `an event of an earlier session that comes during a start is dropped once the key is known`() {
        val earlier = earlierSession()
        StartingVpnManager.duringStart = { engine.onSystemEvent(fatal(earlier)) }

        start()

        assertEquals(TunnelState.CONNECTED, state.value)
        assertEquals(emptyList<ErrorCode>(), errors)
    }

    @Test
    fun `an error of the session being started that comes before its key still ends it`() {
        StartingVpnManager.duringStart = { key -> engine.onSystemEvent(fatal(key)) }

        start()

        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(listOf(ErrorCode.IKE_REFUSED), errors)
    }

    @Test
    fun `a session always-on raised is adopted with its key and ends when the person turns it off`() {
        vpn.startProvisionedVpnProfileSession()
        val key = currentKey()

        assertTrue(engine.adoptSystemSession())
        waitFor(Duration.ofSeconds(1))
        engine.onSystemEvent(turnedOff("an earlier session"))

        assertEquals(TunnelState.CONNECTED, state.value)

        engine.onSystemEvent(turnedOff(key))

        assertEquals(TunnelState.DISCONNECTED, state.value)
        assertEquals(emptyList<ErrorCode>(), errors)
    }

    @Test
    fun `an adopted session is followed while the system refuses the network callback`() {
        RefusingCallbacks.refusals = 1
        vpn.startProvisionedVpnProfileSession()

        assertTrue(engine.adoptSystemSession())
        waitFor(Duration.ofSeconds(1))

        assertEquals(TunnelState.CONNECTED, state.value)
        waitFor(Duration.ofSeconds(6))
        assertEquals(1, shadowOf(connectivity).networkCallbacks.size)
    }

    @Test
    fun `a start goes on while the system refuses the network callback`() {
        RefusingCallbacks.refusals = 1

        start()

        assertEquals(TunnelState.CONNECTED, state.value)
        assertEquals(emptyList<ErrorCode>(), errors)
        waitFor(Duration.ofSeconds(6))
        assertEquals(1, shadowOf(connectivity).networkCallbacks.size)
    }
}
