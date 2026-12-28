package io.verqis.client.util

private const val HEX = "[0-9a-fA-F]"
private const val OPTIONAL_PREFIX = "(?:/[0-9]{1,2})?"

private class Category(val pattern: Regex, val alias: Alias?)

/**
 * Order is observable where categories overlap: a Google token can hold what reads as a key, and a
 * link swallows the address inside it. Character classes are spelled out, as `\d` on Android's ICU
 * also matches non-ASCII digits.
 */
private val CATEGORIES = listOf(
    Category(Regex("""\b(?:GOCSPX-|1//|ya29\.)[A-Za-z0-9_.\-]{16,}"""), null),
    Category(Regex("""\b(?:A(?:KIA|SIA)[A-Z0-9]{16}|YC[A-Za-z0-9_\-]{22,})\b"""), null),
    Category(Regex("""[A-Za-z0-9+/]{43}="""), Alias.KEY),
    Category(Regex("""\b$HEX{64}\b"""), Alias.KEY),
    Category(Regex("""\b$HEX{8}-$HEX{4}-$HEX{4}-$HEX{4}-$HEX{12}\b"""), Alias.ID),
    Category(
        Regex(
            """\b(?:vpn|amnezia|vless|vmess|ss|trojan|hy2|hysteria2|https?)://\S*""",
            RegexOption.IGNORE_CASE
        ),
        null
    ),
    Category(Regex("""\b[0-9]{1,3}(?:\.[0-9]{1,3}){3}$OPTIONAL_PREFIX\b"""), Alias.IP),
    // The lookbehind is what leaves `art::Runtime` and `std::__ndk1` alone.
    Category(Regex("""(?<![A-Za-z0-9_:])(?:$HEX{1,4}:)*$HEX{0,4}::[0-9a-fA-F:]{0,39}"""), Alias.IP),
    Category(Regex("""\b$HEX{1,4}(?::$HEX{1,4}){3,7}\b"""), Alias.IP)
)

/** Addresses, keys and links out, each replaced by a label that does not reveal the value. */
fun redact(text: String): String {
    val key = LogAliases.current()
    return CATEGORIES.fold(text) { redacted, category ->
        category.pattern.replace(redacted) { LogAliases.alias(category.alias, it.value, key) }
    }
}
