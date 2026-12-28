package io.verqis.client

import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

// Two network types as the reading sees them: numbers it only tells apart.
private const val WIFI = 1
private const val MOBILE = 0

internal class AppTrafficTest {

    private val wifi = Result.success(listOf(UidTraffic(10100, 400, 40)))
    private val mobile = Result.success(listOf(UidTraffic(10100, 600, 60), UidTraffic(10200, 5, 5)))
    private val refused = Result.failure<List<UidTraffic>>(IOException("binder"))

    @Test
    fun `both types are summed by uid`() {
        val traffic = wholeTraffic(mapOf(WIFI to wifi, MOBILE to mobile), mutableSetOf())

        assertEquals(
            setOf(UidTraffic(10100, 1000, 100), UidTraffic(10200, 5, 5)),
            traffic.rows.toSet()
        )
        assertEquals(setOf(WIFI, MOBILE), traffic.networkTypes)
    }

    @Test
    fun `a type that answered before and fails now fails the reading`() {
        val answered = mutableSetOf<Int>()
        wholeTraffic(mapOf(WIFI to wifi, MOBILE to mobile), answered)

        assertThrows(IncompleteTrafficException::class.java) {
            wholeTraffic(mapOf(WIFI to wifi, MOBILE to refused), answered)
        }
        assertEquals(
            setOf(UidTraffic(10100, 1000, 100), UidTraffic(10200, 5, 5)),
            wholeTraffic(mapOf(WIFI to wifi, MOBILE to mobile), answered).rows.toSet()
        )
    }

    @Test
    fun `a type that never answered is taken for one the device lacks`() {
        val answered = mutableSetOf<Int>()

        repeat(2) {
            assertEquals(
                TrafficReading(setOf(WIFI), listOf(UidTraffic(10100, 400, 40))),
                wholeTraffic(mapOf(WIFI to wifi, MOBILE to refused), answered)
            )
        }
    }

    @Test
    fun `a type answering at last changes what the reading was summed over`() {
        val answered = mutableSetOf<Int>()
        val wifiOnly = wholeTraffic(mapOf(WIFI to wifi, MOBILE to refused), answered)

        val whole = wholeTraffic(mapOf(WIFI to wifi, MOBILE to mobile), answered)

        assertEquals(setOf(WIFI), wifiOnly.networkTypes)
        assertEquals(setOf(WIFI, MOBILE), whole.networkTypes)
    }

    @Test
    fun `no type answering is a failure, not an empty day`() {
        assertThrows(IncompleteTrafficException::class.java) {
            wholeTraffic(mapOf(WIFI to refused, MOBILE to refused), mutableSetOf())
        }
    }
}
