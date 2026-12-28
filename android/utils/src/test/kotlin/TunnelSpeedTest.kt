package io.verqis.client.util

import android.net.TrafficStats
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class TunnelSpeedTest {

    private var time = 0L
    private var reading = ByteCounts(0, 0)
    private var interfaceAsked: String? = null
    private var name: String? = "tun1"

    private val meter = TunnelSpeedMeter(
        tunnelName = { name },
        counters = {
            interfaceAsked = it
            reading
        },
        now = { time }
    )

    private fun rate(bytes: Long) = Rate(bytes).text

    @Test
    fun `speed is the difference over the elapsed seconds`() {
        reading = ByteCounts(1000, 0)
        meter.reset()

        time = 2000
        reading = ByteCounts(4000, 0)
        val speed = checkNotNull(meter.sample())

        assertEquals(1500L, speed.rx.bytesPerSecond)
        assertEquals("1.46 KiB/s", speed.rx.text)
        assertEquals(0L, speed.tx.bytesPerSecond)
        assertEquals("0 B/s", speed.tx.text)
    }

    @Test
    fun `no change is the special zero value`() {
        reading = ByteCounts(1000, 500)
        meter.reset()

        time = 1000
        val speed = meter.sample()

        assertSame(TunnelSpeed.ZERO, speed)
        assertEquals("0 B/s", TunnelSpeed.ZERO.rx.text)
        assertEquals("0 B/s", TunnelSpeed.ZERO.tx.text)
    }

    @Test
    fun `a sample becomes the base of the next one`() {
        meter.reset()
        time = 1000
        reading = ByteCounts(100, 0)
        meter.sample()

        time = 2000
        reading = ByteCounts(150, 0)

        assertEquals(50L, meter.sample()?.rx?.bytesPerSecond)
    }

    @Test
    fun `the reset reads the current tunnel interface`() {
        meter.reset()

        assertEquals("tun1", interfaceAsked)
    }

    @Test
    fun `tun0 stands in for an unknown name`() {
        name = null

        meter.reset()

        assertEquals("tun0", interfaceAsked)
    }

    @Test
    fun `a replaced interface is read from a base of its own`() {
        reading = ByteCounts(9000, 9000)
        meter.reset()

        name = "tun2"
        time = 1000
        reading = ByteCounts(50_000, 0)
        assertNull(meter.sample())
        assertEquals("tun2", interfaceAsked)

        time = 2000
        reading = ByteCounts(50_300, 0)
        assertEquals(300L, meter.sample()?.rx?.bytesPerSecond)
    }

    @Test
    fun `a name lost for a while keeps the interface and its base`() {
        reading = ByteCounts(1000, 0)
        meter.reset()

        name = null
        time = 1000
        reading = ByteCounts(1500, 0)

        assertEquals(500L, meter.sample()?.rx?.bytesPerSecond)
        assertEquals("tun1", interfaceAsked)
    }

    @Test
    fun `an unsupported counter means no measurement`() {
        reading = ByteCounts(TrafficStats.UNSUPPORTED.toLong(), 0)
        meter.reset()
        assertFalse(meter.isSupported)

        reading = ByteCounts(0, 0)
        meter.reset()
        assertTrue(meter.isSupported)
    }

    @Test
    fun `a counter that went backwards reads as zero and restarts the base`() {
        reading = ByteCounts(5000, 0)
        meter.reset()

        time = 1000
        reading = ByteCounts(100, 0)
        val backwards = meter.sample()

        assertSame(TunnelSpeed.ZERO, backwards)
        time = 2000
        reading = ByteCounts(300, 0)
        assertEquals(200L, meter.sample()?.rx?.bytesPerSecond)
    }

    @Test
    fun `no time passed skips the sample and keeps the base`() {
        reading = ByteCounts(1000, 0)
        meter.reset()

        reading = ByteCounts(2000, 0)
        assertNull(meter.sample())

        time = 1000
        assertEquals(1000L, meter.sample()?.rx?.bytesPerSecond)
    }

    @Test
    fun `an unsupported counter in a later sample skips it and keeps the base`() {
        reading = ByteCounts(1000, 0)
        meter.reset()

        time = 1000
        reading = ByteCounts(TrafficStats.UNSUPPORTED.toLong(), 0)
        assertNull(meter.sample())

        time = 2000
        reading = ByteCounts(3000, 0)
        assertEquals(1000L, meter.sample()?.rx?.bytesPerSecond)
    }

    @Test
    fun `a sample before any reset is skipped`() {
        assertNull(meter.sample())
    }

    @Test
    fun `the text picks a binary unit`() {
        assertEquals("0 B/s", rate(0))
        assertEquals("1023 B/s", rate(1023))
        assertEquals("1 KiB/s", rate(1024))
        assertEquals("1.5 KiB/s", rate(1536))
        assertEquals("1.07 KiB/s", rate(1100))
        assertEquals("5.25 MiB/s", rate(5_505_024))
    }

    @Test
    fun `the unit is chosen after rounding`() {
        assertEquals("1 MiB/s", rate(1_048_575))
    }

    @Test
    fun `the largest unit stands for anything beyond it`() {
        assertEquals("1 TiB/s", rate(1L shl 40))
        assertEquals("1024 TiB/s", rate(1L shl 50))
    }

    @Test
    fun `the text is computed once per value`() {
        val rate = Rate(1536)

        assertSame(rate.text, rate.text)
    }

    @Test
    fun `value and unit are offered apart`() {
        val rate = Rate(5_505_024)

        assertEquals(5.25, rate.value, 0.0)
        assertEquals(RateUnit.MEBIBYTES, rate.unit)
    }
}
