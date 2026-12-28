package io.verqis.client

/** A link or a text as a [String], a file as its bytes. */
sealed interface Imported {
    /**
     * [source] is who the sender says it is, shown and never trusted. [trusted] is set only by the
     * app's own shortcuts, which no other application can start.
     */
    data class Text(val text: String, val source: String? = null, val trusted: Boolean = false) : Imported

    class File(val bytes: ByteArray) : Imported
}

/**
 * Holds what was received until Dart listens: on a cold start by a link the channel attaches only
 * after the receiving activity is done. Lives in the window's process memory and dies with it.
 */
class ImportQueue(private val capacity: Int = DEFAULT_CAPACITY) {
    private val lock = Any()
    private val waiting = ArrayDeque<Imported>()
    private var listener: ((Imported) -> Unit)? = null
    private val delivered = LinkedHashSet<String>()

    /** Whether the item of [request] was offered already: a recreated screen takes again what it saved before. */
    fun delivered(request: String): Boolean = synchronized(lock) { request in delivered }

    /** The oldest is dropped when [capacity] are already waiting. A [request] offered before is not offered again. */
    fun offer(item: Imported, request: String? = null) = synchronized(lock) {
        if (request != null) {
            if (!delivered.add(request)) return@synchronized
            if (delivered.size > REQUESTS_REMEMBERED) delivered.remove(delivered.first())
        }
        val current = listener
        if (current != null) {
            current(item)
            return@synchronized
        }
        if (waiting.size == capacity) waiting.removeFirst()
        waiting.addLast(item)
    }

    /** Hands over everything waiting, oldest first, then each new item at once. */
    fun listen(listener: (Imported) -> Unit) = synchronized(lock) {
        while (waiting.isNotEmpty()) listener(waiting.removeFirst())
        this.listener = listener
    }

    fun stopListening(listener: (Imported) -> Unit) = synchronized(lock) {
        if (this.listener === listener) this.listener = null
    }

    companion object {
        const val DEFAULT_CAPACITY = 4
        private const val REQUESTS_REMEMBERED = 64

        val process = ImportQueue()
    }
}
