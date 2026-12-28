package io.verqis.client.xray

import java.io.Closeable
import java.net.InetAddress
import java.net.SocketException
import java.net.UnknownHostException
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit.MILLISECONDS
import java.util.concurrent.TimeoutException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

private val first: InetAddress = InetAddress.getByAddress(byteArrayOf(198.toByte(), 51, 100, 7))
private val second: InetAddress = InetAddress.getByAddress(byteArrayOf(198.toByte(), 51, 100, 8))

/** The candidate pick of the desktop service's `reachable`, on threads instead of goroutines. */
@RunWith(RobolectricTestRunner::class)
class ReachTest {

    @Test
    fun `a group of silent addresses of one family does not hold the other back`() {
        val silent = (1..4).map { InetAddress.getByName("2001:db8::$it") }
        val dialled = Collections.synchronizedList(mutableListOf<InetAddress>())

        val taken = firstConnecting(silent + first) { address, timeout ->
            dialled += address
            if (address != first) Thread.sleep(timeout.toLong())
            address == first
        }

        assertEquals(first, taken)
        assertEquals(listOf(silent[0], first), dialled.toList())
    }

    @Test
    fun `the families alternate as on the desktop`() {
        val cases = JSONObject(resource("family_order_cases.json")).getJSONArray("cases")
        assertTrue("no cases in the file", cases.length() > 0)
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val given = addressesOf(case.getJSONArray("given"))
            assertEquals("$given", addressesOf(case.getJSONArray("want")), interleaved(given))
        }
    }

    private fun addressesOf(list: JSONArray): List<InetAddress> =
        (0 until list.length()).map { InetAddress.getByName(list.getString(it)) }

    private fun resource(name: String): String =
        checkNotNull(javaClass.classLoader?.getResource(name)) {
            "the cases are not on the test classpath"
        }.readText()

    @Test
    fun `a silent first address gives way to one that takes a connection`() {
        val began = System.nanoTime()

        val taken = firstConnecting(listOf(first, second)) { address, timeout ->
            if (address == first) Thread.sleep(timeout.toLong())
            address == second
        }

        assertEquals(second, taken)
        assertTrue("waited out the silent one", (System.nanoTime() - began) / 1_000_000 < REACH_BUDGET_MILLIS)
    }

    @Test
    fun `a refused first address hands over at once`() {
        val began = System.nanoTime()

        val taken = firstConnecting(listOf(first, second), staggerMillis = 2_000) { address, _ -> address == second }

        assertEquals(second, taken)
        assertTrue("waited out the stagger", (System.nanoTime() - began) / 1_000_000 < 1_000)
    }

    @Test
    fun `the probes still dialling are cut off once an address is taken`() {
        val hangs = CountDownLatch(1)
        val ended = CountDownLatch(1)

        val taken = firstConnecting(listOf(first, second), staggerMillis = 10) { address, _ ->
            if (address == second) return@firstConnecting true
            try {
                hold(Closeable { hangs.countDown() }) { hangs.await() }
            } finally {
                ended.countDown()
            }
            false
        }

        assertEquals(second, taken)
        assertTrue("the silent one was left dialling", ended.await(REACH_BUDGET_MILLIS / 2, MILLISECONDS))
    }

    @Test
    fun `a socket that comes after the choice is closed without being used`() {
        val dials = Dials()
        var closed = false
        dials.close()

        assertThrows(SocketException::class.java) { dials.hold(Closeable { closed = true }) { fail("dialled") } }

        assertTrue(closed)
    }

    @Test
    fun `nothing is taken when no address connects`() {
        assertNull(firstConnecting(listOf(first, second)) { _, _ -> false })
    }

    @Test
    fun `nothing is taken past the budget`() {
        val taken = firstConnecting(listOf(first, second), budgetMillis = 300) { _, timeout ->
            Thread.sleep(timeout.toLong())
            false
        }

        assertNull(taken)
    }

    @Test
    fun `a balancer of silent servers is probed within one budget`() {
        val names = (0 until REACH_AT_ONCE).map { "s$it.example.org" }
        val began = System.nanoTime()

        val answers = eachWithin(names, budgetMillis = 300, lookup = { it }) { name, _, leftMillis ->
            Thread.sleep(leftMillis)
            name
        }

        val waited = (System.nanoTime() - began) / 1_000_000
        assertTrue("waited $waited ms", waited < 1_000)
        assertEquals(names, answers.map { it.getOrThrow() })
    }

    // Whether a lookup past the first batch begins before the results are read is up to the scheduler.
    @Test
    fun `servers past those probed at once cost the start no second budget`() {
        val names = (0 until 40).map { "s$it.example.org" }
        val began = System.nanoTime()

        val answers = eachWithin(names, budgetMillis = 300, lookup = { it }) { name, _, leftMillis ->
            Thread.sleep(leftMillis)
            name
        }

        val waited = (System.nanoTime() - began) / 1_000_000
        assertTrue("waited $waited ms", waited < 1_000)
        assertEquals(names.take(REACH_AT_ONCE), answers.take(REACH_AT_ONCE).map { it.getOrThrow() })
        answers.drop(REACH_AT_ONCE).forEachIndexed { index, answer ->
            val name = names[REACH_AT_ONCE + index]
            assertTrue(
                "$name answered $answer",
                answer.getOrNull() == name || answer.exceptionOrNull() is TimeoutException,
            )
        }
    }

    @Test
    fun `a spare server's lookup does not hold the start past the budget`() {
        val names = (0 until 33).map { "s$it.example.org" }
        val release = CountDownLatch(1)
        val began = System.nanoTime()

        val answers = eachWithin(names, budgetMillis = 300, lookup = { name ->
            if (name != names[0]) release.await()
            name
        }) { _, _, leftMillis -> leftMillis }

        val waited = (System.nanoTime() - began) / 1_000_000
        release.countDown()
        assertTrue("waited $waited ms", waited < 1_000)
        assertTrue("the server itself was cut short", answers[0].isSuccess)
        assertTrue(answers.drop(1).all { it.exceptionOrNull() is TimeoutException })
    }

    @Test
    fun `the server itself is waited for past the budget`() {
        val answers = eachWithin(listOf("vpn.example.org", "spare.example.org"), budgetMillis = 100, lookup = { name ->
            Thread.sleep(if (name == "vpn.example.org") 300 else 2_000)
            name
        }) { name, _, leftMillis -> name to leftMillis }

        assertEquals("vpn.example.org" to 0L, answers[0].getOrThrow())
        assertTrue(answers[1].exceptionOrNull() is TimeoutException)
    }

    @Test
    fun `the budget a probe is given is read after the lookup`() {
        val answers = eachWithin(listOf("vpn.example.org"), budgetMillis = 500, lookup = { Thread.sleep(300) }) { _, _, leftMillis ->
            leftMillis
        }

        assertTrue("left ${answers[0].getOrThrow()} ms", answers[0].getOrThrow() <= 200)
    }

    @Test
    fun `a spare server probing to the deadline keeps its answer`() {
        val names = listOf("vpn.example.org", "spare.example.org")

        val answers = eachWithin(names, budgetMillis = 300, lookup = { it }) { name, _, leftMillis ->
            Thread.sleep(leftMillis + 100)
            name
        }

        assertEquals(names, answers.map { it.getOrThrow() })
    }

    @Test
    fun `what one server threw stays with that server`() {
        val answers = eachWithin(listOf("a", "b"), lookup = { name ->
            if (name == "a") throw UnknownHostException(name)
            name
        }) { name, _, _ -> name }

        assertTrue(answers[0].exceptionOrNull() is UnknownHostException)
        assertEquals("b", answers[1].getOrThrow())
    }
}
