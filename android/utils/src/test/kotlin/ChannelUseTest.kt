package io.verqis.client.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChannelUseTest {

    private val first = 101L
    private val second = 202L

    @Test
    fun `a held request waits until a link comes`() {
        val use = ChannelUse()

        use.held()

        assertEquals(SecondChannelState.WAITING, use.state)
    }

    @Test
    fun `a link that fits is handed over`() {
        val use = ChannelUse().apply { held() }

        assertEquals(first, use.available(first, fits = true))
        assertEquals(SecondChannelState.OFFERED, use.state)
    }

    @Test
    fun `losing a link nobody uses leaves the chosen one alone`() {
        val use = ChannelUse().apply { held() }
        use.available(second, fits = true)

        assertNull(use.lost(first, blocked = false))
        assertEquals(second, use.channel)
        assertEquals(SecondChannelState.OFFERED, use.state)
    }

    @Test
    fun `losing the chosen link takes it away and waits again`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.lost(first, blocked = false))
        assertEquals(SecondChannelState.WAITING, use.state)
    }

    @Test
    fun `a block on the chosen link is named`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.lost(first, blocked = true))
        assertEquals(SecondChannelState.BLOCKED, use.state)
    }

    @Test
    fun `a link too small for the session is named and not handed over`() {
        val use = ChannelUse().apply { held() }

        assertNull(use.available(first, fits = false))
        assertEquals(SecondChannelState.TOO_SMALL, use.state)
    }

    @Test
    fun `the chosen link shrinking below the session is let go`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.available(first, fits = false))
        assertEquals(SecondChannelState.TOO_SMALL, use.state)
    }

    @Test
    fun `another link too small does not unseat the chosen one`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertNull(use.available(second, fits = false))
        assertEquals(first, use.channel)
        assertEquals(SecondChannelState.OFFERED, use.state)
    }

    @Test
    fun `asking for another kind of link takes the chosen one away and waits`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.moved())
        assertEquals(0L, use.channel)
        assertEquals(SecondChannelState.WAITING, use.state)
    }

    @Test
    fun `asking for another kind with nothing chosen changes nothing to hand over`() {
        val use = ChannelUse().apply { held() }

        assertNull(use.moved())
        assertEquals(SecondChannelState.WAITING, use.state)
    }

    @Test
    fun `dropping the request forgets everything`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        use.dropped()

        assertEquals(0L, use.channel)
        assertEquals(SecondChannelState.OFF, use.state)
    }

    @Test
    fun `a session without room lets the chosen link go and says why`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        use.noRoom()

        assertEquals(0L, use.channel)
        assertEquals(SecondChannelState.NO_ROOM, use.state)
        assertEquals(SecondChannelState.NO_ROOM, use.state.underBudget(spent = true))
    }

    @Test
    fun `a link let go for the budget says so`() {
        assertEquals(SecondChannelState.BUDGET, SecondChannelState.OFF.underBudget(spent = true))
        assertEquals(SecondChannelState.OFF, SecondChannelState.OFF.underBudget(spent = false))
        assertEquals(SecondChannelState.USING, SecondChannelState.USING.underBudget(spent = true))
    }

    @Test
    fun `the engine says what became of an offered link`() {
        val offered = SecondChannelState.OFFERED

        assertEquals(SecondChannelState.USING, offered.asCarried(attached = true, room = true))
        assertEquals(SecondChannelState.NO_ROOM, offered.asCarried(attached = false, room = false))
        assertEquals(SecondChannelState.WAITING, offered.asCarried(attached = false, room = true))
        assertEquals(
            SecondChannelState.REFUSED,
            offered.asCarried(attached = false, room = true, refused = true)
        )
        assertEquals(
            SecondChannelState.USING,
            offered.asCarried(attached = true, room = true, refused = true)
        )
        assertEquals(
            SecondChannelState.BLOCKED,
            SecondChannelState.BLOCKED.asCarried(attached = false, room = true)
        )
    }

    @Test
    fun `an offered link is carried only once the engine says it bound it`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.carried)
        use.engineSaid(SecondChannelState.OFFERED.asCarried(attached = false, room = true, refused = true).wire, 0L)
        assertEquals(0L, use.carried)
        use.engineSaid(SecondChannelState.USING.wire, first)
        assertEquals(first, use.carried)
    }

    @Test
    fun `the engine's word does not carry over to the next link`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.USING.wire, first)

        use.available(second, fits = true)
        assertEquals(0L, use.carried)

        use.lost(second, blocked = false)
        use.available(second, fits = true)
        assertEquals(0L, use.carried)
    }

    @Test
    fun `a link let go is carried no more`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.USING.wire, first)

        use.lost(first, blocked = true)

        assertEquals(0L, use.carried)
    }

    @Test
    fun `the engine using a link nobody handed it carries nothing`() {
        val use = ChannelUse().apply { held() }

        use.engineSaid(SecondChannelState.USING.wire, first)

        assertEquals(0L, use.carried)
    }

    @Test
    fun `the engine names a family an attached link has no route to`() {
        val offered = SecondChannelState.OFFERED

        assertEquals(SecondChannelState.NO_PATH_IPV4, offered.asCarried(attached = true, room = true, noPathTo = 4))
        assertEquals(SecondChannelState.NO_PATH_IPV6, offered.asCarried(attached = true, room = true, noPathTo = 6))
        assertEquals(SecondChannelState.WAITING, offered.asCarried(attached = false, room = true, noPathTo = 4))
    }

    @Test
    fun `a link without a route to the server is let go and says which family`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)

        assertEquals(0L, use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first))
        assertEquals(0L, use.channel)
        assertEquals(SecondChannelState.NO_PATH_IPV4, use.state)
    }

    @Test
    fun `a word about the link before the one handed over leaves the new one alone`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.available(second, fits = true)

        assertNull(use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first))
        assertEquals(second, use.channel)
        assertEquals(SecondChannelState.OFFERED, use.state)

        use.engineSaid(SecondChannelState.USING.wire, first)
        assertEquals(0L, use.carried)
        use.engineSaid(SecondChannelState.USING.wire, second)
        assertEquals(second, use.carried)
    }

    @Test
    fun `no route said with nothing handed over lets nothing go`() {
        val use = ChannelUse().apply { held() }

        assertNull(use.engineSaid(SecondChannelState.NO_PATH_IPV6.wire, first))
        assertEquals(SecondChannelState.WAITING, use.state)
    }

    @Test
    fun `once the server's family is known a link without it is not handed over`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first)

        assertNull(use.available(second, fits = true, LinkFamilies(ipv4 = false, ipv6 = true)))
        assertEquals(SecondChannelState.NO_PATH_IPV4, use.state)
        assertEquals(second, use.available(second, fits = true, LinkFamilies(ipv4 = true, ipv6 = true)))
        assertEquals(SecondChannelState.OFFERED, use.state)
    }

    @Test
    fun `a link without the server's family does not unseat the chosen one`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.NO_PATH_IPV6.wire, first)
        use.available(second, fits = true)

        assertNull(use.available(first, fits = true, LinkFamilies(ipv4 = true, ipv6 = false)))
        assertEquals(second, use.channel)
    }

    @Test
    fun `a family not known yet lets any link try`() {
        val use = ChannelUse().apply { held() }

        assertEquals(first, use.available(first, fits = true, LinkFamilies(ipv4 = false, ipv6 = false)))
    }

    @Test
    fun `a change of peer forgets the server's family and waits again`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first)

        use.peerChanged()

        assertEquals(SecondChannelState.WAITING, use.state)
        assertEquals(first, use.available(first, fits = true, LinkFamilies(ipv4 = false, ipv6 = true)))
    }

    @Test
    fun `no route said by a poll from before the change of peer keeps the link`() {
        val use = ChannelUse()
        use.available(first, fits = true)
        val polled = use.peer

        use.peerChanged()

        assertNull(use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first, polled))
        assertEquals(first, use.channel)
        assertEquals(second, use.available(second, fits = true, LinkFamilies(ipv4 = false, ipv6 = true)))
    }

    @Test
    fun `a new session forgets the server's family`() {
        val use = ChannelUse().apply { held() }
        use.available(first, fits = true)
        use.engineSaid(SecondChannelState.NO_PATH_IPV4.wire, first)

        use.dropped()
        use.held()

        assertEquals(first, use.available(first, fits = true, LinkFamilies(ipv4 = false, ipv6 = true)))
    }
}
