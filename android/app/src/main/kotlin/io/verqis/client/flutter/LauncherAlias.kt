package io.verqis.client.flutter

enum class AliasChange {
    ENABLE,

    /** The manifest answers for it again. */
    RESET,

    /** For the one alias the manifest enables. */
    DISABLE,
}

/**
 * [pinned] carry a state of their own. [wanted] comes first, so one-at-a-time writes never leave
 * the app without an entry. Empty when nothing changes: this runs at every start, and even a no-op
 * write makes every launcher rebuild its list. Reset rather than disable where the manifest already does.
 */
fun launcherAliasChanges(
    wanted: String,
    live: Set<String>,
    pinned: Set<String>,
): Map<String, AliasChange> {
    if (live.size == 1 && live.contains(wanted)) return emptyMap()

    val changes = LinkedHashMap<String, AliasChange>()
    // Already live by a state of its own.
    if (!(live.contains(wanted) && pinned.contains(wanted))) {
        changes[wanted] = AliasChange.ENABLE
    }
    for (other in live) {
        if (other == wanted) continue
        changes[other] = if (pinned.contains(other)) AliasChange.RESET else AliasChange.DISABLE
    }
    return changes
}
