import io.verqis.client.flutter.AliasChange
import io.verqis.client.flutter.launcherAliasChanges
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LauncherAliasTest {

    private val legacy = "io.verqis.client.LauncherLegacyOnDark"
    private val ocean = "io.verqis.client.LauncherOceanOnDark"
    private val mint = "io.verqis.client.LauncherMintOnLight"

    @Test
    fun `the mark already on is not written again`() {
        assertTrue(
            launcherAliasChanges(ocean, live = setOf(ocean), pinned = setOf(ocean)).isEmpty()
        )
        // The first run: nothing set, the manifest makes the entry.
        assertTrue(
            launcherAliasChanges(legacy, live = setOf(legacy), pinned = emptySet()).isEmpty()
        )
    }

    @Test
    fun `the one the manifest enables is named disabled`() {
        assertEquals(
            mapOf(ocean to AliasChange.ENABLE, legacy to AliasChange.DISABLE),
            launcherAliasChanges(ocean, live = setOf(legacy), pinned = emptySet())
        )
    }

    @Test
    fun `an alias that was chosen before goes back to the manifest`() {
        assertEquals(
            mapOf(mint to AliasChange.ENABLE, ocean to AliasChange.RESET),
            launcherAliasChanges(mint, live = setOf(ocean), pinned = setOf(ocean))
        )
    }

    @Test
    fun `the new entry is written before the old one goes`() {
        val changes = launcherAliasChanges(mint, live = setOf(ocean), pinned = setOf(ocean))

        // One at a time, the other order drops the app from the launcher in between.
        assertEquals(mint, changes.keys.first())
    }

    @Test
    fun `an entry left live beside the wanted one is taken away`() {
        assertEquals(
            mapOf(ocean to AliasChange.RESET, legacy to AliasChange.DISABLE),
            launcherAliasChanges(mint, live = setOf(mint, ocean, legacy), pinned = setOf(mint, ocean))
        )
    }
}
