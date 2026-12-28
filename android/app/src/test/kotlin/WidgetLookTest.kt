import io.verqis.client.WidgetFaceKind
import io.verqis.client.WidgetLook
import io.verqis.client.WidgetSetup
import io.verqis.client.WidgetSize
import io.verqis.client.widgetBackgroundAlpha
import io.verqis.client.widgetTransparencyOf
import org.junit.Assert.assertEquals
import org.junit.Test

class WidgetLookTest {

    @Test
    fun `a value off the step lands on the nearest one`() {
        assertEquals(30, widgetTransparencyOf(30))
        assertEquals(30, widgetTransparencyOf(27))
        assertEquals(30, widgetTransparencyOf(34))
    }

    @Test
    fun `a value out of range is held inside it`() {
        assertEquals(0, widgetTransparencyOf(-20))
        assertEquals(100, widgetTransparencyOf(250))
    }

    @Test
    fun `no transparency is a solid card and full is none`() {
        assertEquals(255, widgetBackgroundAlpha(0))
        assertEquals(0, widgetBackgroundAlpha(100))
        assertEquals(127, widgetBackgroundAlpha(50))
    }

    @Test
    fun `a widget placed from now on starts from the shared transparency`() {
        assertEquals(40, WidgetLook(transparency = 40).setupOf(3).transparency)
    }

    @Test
    fun `the shared slider moves every widget placed already`() {
        val look = WidgetLook(widgets = mapOf(1 to WidgetSetup(transparency = 10), 2 to WidgetSetup(transparency = 90)))

        val moved = look.withTransparencyForAll(60)

        assertEquals(60, moved.transparency)
        assertEquals(listOf(60, 60), moved.widgets.values.map { it.transparency })
    }

    @Test
    fun `a size without a choice shows its default face`() {
        WidgetSize.entries.forEach { size ->
            assertEquals(WidgetFaceKind.default(size), WidgetSetup().face(size))
            assertEquals(size, WidgetFaceKind.default(size).size)
        }
    }

    @Test
    fun `a face chosen for one size leaves the others alone`() {
        val setup = WidgetSetup().with(WidgetFaceKind.RING)

        assertEquals(WidgetFaceKind.RING, setup.face(WidgetSize.ONE_BY_ONE))
        assertEquals(WidgetFaceKind.default(WidgetSize.TWO_BY_ONE), setup.face(WidgetSize.TWO_BY_ONE))
    }

    /** A name an older or newer build wrote, or one stored under the wrong size, falls back. */
    @Test
    fun `a face that is not one of the size falls back to the default`() {
        val setup = WidgetSetup(faces = mapOf(WidgetSize.ONE_BY_ONE.name to "GONE", WidgetSize.TWO_BY_ONE.name to WidgetFaceKind.GLASS.name))

        assertEquals(WidgetFaceKind.default(WidgetSize.ONE_BY_ONE), setup.face(WidgetSize.ONE_BY_ONE))
        assertEquals(WidgetFaceKind.default(WidgetSize.TWO_BY_ONE), setup.face(WidgetSize.TWO_BY_ONE))
    }
}
