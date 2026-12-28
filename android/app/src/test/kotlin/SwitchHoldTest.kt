import io.verqis.client.SwitchHold
import java.io.Closeable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SwitchHoldTest {

    private class Interface : Closeable {
        var closed = false

        override fun close() {
            closed = true
        }
    }

    private val raised = mutableListOf<Interface>()
    private val hold = SwitchHold { Interface().also { raised += it } }

    @Test
    fun `a hold raises one interface and closes it once let go`() {
        hold.hold()

        assertTrue(hold.isHeld)
        assertTrue(hold.release())
        assertFalse(hold.release())
        assertEquals(1, raised.size)
        assertTrue(raised.single().closed)
    }

    @Test
    fun `a second hold keeps the interface and the first deadline ends nothing`() {
        val first = checkNotNull(hold.hold())
        val second = checkNotNull(hold.hold())

        assertFalse(hold.expire(first))
        assertTrue(hold.isHeld)
        assertEquals(1, raised.size)
        assertTrue(hold.expire(second))
        assertTrue(raised.single().closed)
    }

    @Test
    fun `a deadline of a hold already let go leaves the next one standing`() {
        val earlier = checkNotNull(hold.hold())
        hold.release()
        hold.hold()

        assertFalse(hold.expire(earlier))
        assertTrue(hold.isHeld)
    }

    @Test
    fun `a refused interface holds nothing`() {
        val refused = SwitchHold { null }

        assertNull(refused.hold())
        assertFalse(refused.isHeld)
        assertFalse(refused.release())
    }
}
