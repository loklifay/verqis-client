package io.verqis.client.flutter

import android.os.Bundle
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** [expired] when the deadline passed rather than the other side going away. */
internal class NoAnswerException(message: String, val expired: Boolean) : Exception(message)

/**
 * Questions put to another process by number. Each waits under its own deadline and leaves the
 * table however it ends, so a late answer finds nothing to complete and a process that never
 * answers keeps no caller waiting. Main thread only.
 */
internal class PendingQuestions {

    private val waiting = mutableMapOf<Int, CompletableDeferred<Bundle>>()
    private var next = 0

    val isEmpty: Boolean get() = waiting.isEmpty()

    /** [send] puts the question's number into the message, throws [NoAnswerException]. */
    suspend fun ask(deadlineMillis: Long, send: (question: Int) -> Unit): Bundle {
        val question = next++
        val answer = CompletableDeferred<Bundle>()
        waiting[question] = answer
        try {
            send(question)
            return withTimeoutOrNull(deadlineMillis) { answer.await() }
                ?: throw NoAnswerException("No answer in $deadlineMillis ms", expired = true)
        } finally {
            waiting.remove(question)
        }
    }

    /** False for a question no longer waited for. */
    fun answer(question: Int, reply: Bundle): Boolean = waiting.remove(question)?.complete(reply) ?: false

    fun fail(question: Int, reason: String) {
        waiting.remove(question)?.completeExceptionally(NoAnswerException(reason, expired = false))
    }

    fun failAll(reason: String) {
        val all = waiting.values.toList()
        waiting.clear()
        all.forEach { it.completeExceptionally(NoAnswerException(reason, expired = false)) }
    }
}
