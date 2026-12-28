package io.verqis.client

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

private const val FIRST_RETRY_MILLIS = 100L
private const val LAST_RETRY_MILLIS = 5_000L

/**
 * Writes the newest value on a coroutine of its own: whoever offers never waits on the disk,
 * and values offered during a write fold into the last of them. [write] answers whether the value
 * reached the disk. One that did not is tried again until it does or a newer value takes its place.
 */
class LatestWriter<T : Any>(scope: CoroutineScope, private val write: suspend (T) -> Boolean) {
    private val turn = Mutex()
    private val newest = MutableStateFlow(0L)
    private val latest = MutableStateFlow<Pair<Long, T>?>(null)
    private val written = MutableStateFlow(0L)

    init {
        scope.launch {
            latest.filterNotNull().collect { (number, value) ->
                var pause = FIRST_RETRY_MILLIS
                while (true) {
                    if (attempt(number, value) != false) return@collect
                    val newer = withTimeoutOrNull(pause) { newest.first { it > number } }
                    if (newer != null) return@collect
                    pause = (pause * 2).coerceAtMost(LAST_RETRY_MILLIS)
                }
            }
        }
    }

    /** Null when a newer value was taken before this one reached the disk. */
    private suspend fun attempt(number: Long, value: T): Boolean? = turn.withLock {
        if (newest.value > number) return@withLock null
        write(value).also { if (it) written.update { done -> maxOf(done, number) } }
    }

    fun offer(value: T) {
        latest.value = newest.updateAndGet { it + 1 } to value
    }

    /**
     * Writes [value] now, for a caller that has to answer whether it reached the disk. It takes the
     * place of anything offered before, so a refused offer retried later cannot land over it. True
     * also when a newer value took its place while it waited for its turn.
     */
    suspend fun writeNow(value: T): Boolean {
        val number = newest.updateAndGet { it + 1 }
        return attempt(number, value) ?: true
    }

    /**
     * Returns once the last value offered is on the disk, for an owner about to cancel the scope.
     * A disk that keeps refusing holds it until the owner's own deadline.
     */
    suspend fun settled() {
        val wanted = latest.value?.first ?: return
        written.first { it >= wanted }
    }
}
