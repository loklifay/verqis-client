package io.verqis.client.util

/** The identifiers must stay stable across builds: two reports are compared by them. */
enum class Unexpected(val scope: String, val kind: String) {
    BINDING_DIED("tunnel", "binding.died"),
    BIND_REFUSED("tunnel", "bind.refused"),
    WIDGET_UNPAINTED("widget", "update.failed")
}

data class Failure(val atMillis: Long, val scope: String, val kind: String)

/**
 * Kept even with the log off: a kind and a moment name no address or host. This process only,
 * the engines' own processes report through the shared log file.
 */
object Failures {

    /** The same cap as the other two halves. */
    private const val KEPT = 50

    private val kept = ArrayDeque<Failure>()

    private var counted = 0

    @Synchronized
    fun record(what: Unexpected) {
        counted++
        if (kept.size == KEPT) kept.removeFirst()
        kept.addLast(Failure(System.currentTimeMillis(), what.scope, what.kind))
    }

    /** Oldest first. */
    @Synchronized
    fun kept(): List<Failure> = kept.toList()

    /** Keeps counting after [kept] has wrapped. */
    @Synchronized
    fun total(): Int = counted

    @Synchronized
    fun clear() {
        kept.clear()
        counted = 0
    }
}
