import io.verqis.client.ACTION_EXTERNAL_CONNECT
import io.verqis.client.ACTION_EXTERNAL_DISCONNECT
import io.verqis.client.ACTION_EXTERNAL_PREFIX
import io.verqis.client.ACTION_EXTERNAL_TOGGLE
import io.verqis.client.ExternalCommand
import io.verqis.client.ExternalControl
import io.verqis.client.ExternalDecision
import io.verqis.client.ExternalRefusal
import io.verqis.client.LOCALE_RESULT_SATISFIED
import io.verqis.client.LOCALE_RESULT_UNKNOWN
import io.verqis.client.LOCALE_RESULT_UNSATISFIED
import io.verqis.client.PLUGIN_VARIABLE_RESULT
import io.verqis.client.PluginResult
import io.verqis.client.TASKER_RESULT_FAILED
import io.verqis.client.TASKER_RESULT_OK
import io.verqis.client.answerCondition
import io.verqis.client.decideExternal
import io.verqis.client.pluginResultOf
import io.verqis.client.protocol.TunnelState
import io.verqis.client.recipientOf
import io.verqis.client.toggleOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExternalControlTest {

    private val on = ExternalControl(enabled = true, secret = "AbCdEf0123456789")

    @Test
    fun `the recipient of the secret is named by its package as well as its label`() {
        assertEquals(
            "Tasker (com.example.lookalike)",
            recipientOf("Tasker", "com.example.lookalike")
        )
        assertEquals("com.example.hidden", recipientOf("com.example.hidden", "com.example.hidden"))
    }

    @Test
    fun `a command with the right secret is carried out`() {
        assertEquals(
            ExternalDecision.Run(ExternalCommand.CONNECT),
            decideExternal(ACTION_EXTERNAL_CONNECT, on.secret, on)
        )
        assertEquals(
            ExternalDecision.Run(ExternalCommand.DISCONNECT),
            decideExternal(ACTION_EXTERNAL_DISCONNECT, on.secret, on)
        )
        assertEquals(
            ExternalDecision.Run(ExternalCommand.TOGGLE),
            decideExternal(ACTION_EXTERNAL_TOGGLE, on.secret, on)
        )
    }

    @Test
    fun `a switched off application answers nothing but the refusal`() {
        assertEquals(
            ExternalDecision.Refuse(ExternalRefusal.DISABLED),
            decideExternal(ACTION_EXTERNAL_CONNECT, on.secret, ExternalControl.disabled)
        )
    }

    @Test
    fun `a wrong secret is refused`() {
        assertEquals(
            ExternalDecision.Refuse(ExternalRefusal.SECRET),
            decideExternal(ACTION_EXTERNAL_CONNECT, "AbCdEf0123456780", on)
        )
    }

    @Test
    fun `a missing secret is refused`() {
        assertEquals(
            ExternalDecision.Refuse(ExternalRefusal.SECRET),
            decideExternal(ACTION_EXTERNAL_CONNECT, null, on)
        )
    }

    @Test
    fun `a secret of another length is refused before it is compared`() {
        assertEquals(
            ExternalDecision.Refuse(ExternalRefusal.SECRET),
            decideExternal(ACTION_EXTERNAL_CONNECT, "${on.secret}0", on)
        )
    }

    /** Switched on with nothing to check against would accept an empty extra. */
    @Test
    fun `an empty secret on this side lets nothing through`() {
        assertEquals(
            ExternalDecision.Refuse(ExternalRefusal.SECRET),
            decideExternal(
                ACTION_EXTERNAL_CONNECT,
                "",
                ExternalControl(enabled = true, secret = "")
            )
        )
    }

    @Test
    fun `an action nothing here claims is ignored rather than refused`() {
        assertEquals(
            ExternalDecision.Ignore,
            decideExternal("io.verqis.client.action.external.reboot", on.secret, on)
        )
        assertEquals(ExternalDecision.Ignore, decideExternal(null, on.secret, on))
    }

    /** The app's command model writes the fixture, one command a line. */
    @Test
    fun `the plugin takes the commands the app's model gives it and no other`() {
        val fixture = checkNotNull(javaClass.classLoader?.getResource("external_commands.json")).readText()
        val given = Regex(""""word": "(\w+)", "entrances": \[([^\]]*)]""").findAll(fixture)
            .filter { "\"plugin\"" in it.groupValues[2] }
            .map { it.groupValues[1] }
            .toSet()

        assertEquals(
            given,
            ExternalCommand.entries.map { it.action.removePrefix(ACTION_EXTERNAL_PREFIX) }.toSet()
        )
        assertTrue(given.isNotEmpty())
    }

    /** Whichever application wants the answer's permission can declare it. */
    @Test
    fun `a refusal that means «not for you» carries no state`() {
        assertFalse(ExternalRefusal.DISABLED.tellsState)
        assertFalse(ExternalRefusal.SECRET.tellsState)
        assertTrue(ExternalRefusal.PERMISSION.tellsState)
        assertTrue(ExternalRefusal.NO_CONFIG.tellsState)
    }

    @Test
    fun `toggle follows the state the tunnel is in`() {
        assertEquals(ExternalCommand.DISCONNECT, toggleOf(TunnelState.CONNECTED))
        assertEquals(ExternalCommand.DISCONNECT, toggleOf(TunnelState.CONNECTING))
        assertEquals(ExternalCommand.DISCONNECT, toggleOf(TunnelState.RECONNECTING))
        assertEquals(ExternalCommand.DISCONNECT, toggleOf(TunnelState.WAITING))
        assertEquals(ExternalCommand.CONNECT, toggleOf(TunnelState.DISCONNECTED))
        assertEquals(ExternalCommand.CONNECT, toggleOf(TunnelState.DISCONNECTING))
        assertEquals(ExternalCommand.CONNECT, toggleOf(TunnelState.UNKNOWN))
    }

    @Test
    fun `a condition with the right secret answers by the state`() {
        assertEquals(
            LOCALE_RESULT_SATISFIED,
            answerCondition("connected", on.secret, on, TunnelState.CONNECTED)
        )
        assertEquals(
            LOCALE_RESULT_UNSATISFIED,
            answerCondition("connected", on.secret, on, TunnelState.DISCONNECTED)
        )
        assertEquals(
            LOCALE_RESULT_SATISFIED,
            answerCondition("disconnected", on.secret, on, TunnelState.DISCONNECTED)
        )
    }

    @Test
    fun `a state on its way somewhere satisfies neither condition`() {
        for (state in listOf(
            TunnelState.CONNECTING,
            TunnelState.RECONNECTING,
            TunnelState.DISCONNECTING,
            TunnelState.WAITING
        )) {
            assertEquals(LOCALE_RESULT_UNSATISFIED, answerCondition("connected", on.secret, on, state))
            assertEquals(LOCALE_RESULT_UNSATISFIED, answerCondition("disconnected", on.secret, on, state))
        }
    }

    /** Unsatisfied would read as «the tunnel is down» to whoever was refused. */
    @Test
    fun `a refused query tells nothing about the state`() {
        val refused = listOf(
            answerCondition("connected", on.secret, ExternalControl.disabled, TunnelState.CONNECTED),
            answerCondition("connected", "AbCdEf0123456780", on, TunnelState.CONNECTED),
            answerCondition("connected", null, on, TunnelState.CONNECTED),
            answerCondition("connected", "", ExternalControl(enabled = true, secret = ""), TunnelState.CONNECTED),
            answerCondition("paused", on.secret, on, TunnelState.CONNECTED)
        )
        refused.forEach { assertEquals(LOCALE_RESULT_UNKNOWN, it) }
    }

    /** Set on success too, or a task firing twice reads the first refusal. */
    @Test
    fun `a fired plugin action hands back done or the refusal`() {
        assertEquals(
            PluginResult(TASKER_RESULT_OK, mapOf(PLUGIN_VARIABLE_RESULT to "done")),
            pluginResultOf(ExternalDecision.Run(ExternalCommand.TOGGLE))
        )
        assertEquals(
            PluginResult(TASKER_RESULT_FAILED, mapOf(PLUGIN_VARIABLE_RESULT to "permission")),
            pluginResultOf(ExternalDecision.Refuse(ExternalRefusal.PERMISSION))
        )
        assertEquals(
            PluginResult(TASKER_RESULT_FAILED, emptyMap()),
            pluginResultOf(ExternalDecision.Ignore)
        )
    }
}
