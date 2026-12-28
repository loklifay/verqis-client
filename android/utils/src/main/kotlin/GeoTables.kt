package io.verqis.client.util

import android.content.Context
import java.io.File

private val DIGEST = Regex("^[0-9a-f]{64}$")

/**
 * Downloaded on demand into `filesDir/geo`, the Flutter support directory: a contract between the
 * interface and both engines (XRay gets the directory, the AmneziaWG router the path of each table).
 */
object GeoTables {
    private const val DIRECTORY = "geo"
    private val KINDS = setOf("geoip", "geosite")

    /** A sibling of [DIRECTORY], so XRay names these `ext:../geo-provider/<file>:<code>`. */
    private const val PROVIDER_DIRECTORY = "geo-provider"

    fun directory(context: Context): File = File(context.filesDir, DIRECTORY)

    fun providerDirectory(context: Context): File = File(context.filesDir, PROVIDER_DIRECTORY)

    /** The device's own table, null where none is installed. */
    fun table(context: Context, kind: String): File? {
        if (kind !in KINDS) return null
        return File(directory(context), "$kind.dat").takeIf { it.isFile && it.length() > 0 }
    }

    /** A subscription provider's trimmed table, named by the SHA-256 of its bytes, null where none is installed. */
    fun providerTable(context: Context, kind: String, digest: String): File? {
        if (kind !in KINDS || !DIGEST.matches(digest)) return null
        return File(providerDirectory(context), "$kind-$digest.dat").takeIf { it.isFile && it.length() > 0 }
    }
}

/** The names and zones of a list rule, written by the interface into `filesDir/rule-lists` and read by the router. */
object RuleLists {
    private const val DIRECTORY = "rule-lists"

    fun directory(context: Context): File = File(context.filesDir, DIRECTORY)

    /** The list named by the SHA-256 of its bytes, null where none is installed. */
    fun list(context: Context, digest: String): File? {
        if (!DIGEST.matches(digest)) return null
        return File(directory(context), "$digest.list").takeIf { it.isFile && it.length() > 0 }
    }
}
