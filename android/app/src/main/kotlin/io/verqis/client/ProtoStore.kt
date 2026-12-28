package io.verqis.client

import android.app.Application
import androidx.datastore.core.CorruptionException
import androidx.datastore.core.DataStore
import androidx.datastore.core.MultiProcessDataStoreFactory
import androidx.datastore.core.Serializer
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.dataStoreFile
import io.verqis.client.util.Log
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.flow.retryWhen
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.protobuf.ProtoBuf

private const val FIRST_REREAD_MILLIS = 250L
private const val LAST_REREAD_MILLIS = 30_000L

internal fun rereadPause(attempt: Long): Long =
    (FIRST_REREAD_MILLIS shl attempt.coerceAtMost(7).toInt()).coerceAtMost(LAST_REREAD_MILLIS)

/**
 * Not `SharedPreferences`: several processes read it, and `MODE_MULTI_PROCESS` is broken. An
 * unreadable document answers the default, and a failed write leaves the last one standing.
 */
@OptIn(ExperimentalSerializationApi::class)
class ProtoStore<T : Any>(
    private val name: String,
    private val default: T,
    private val format: KSerializer<T>,
    private val tag: String
) {
    private val serializer = object : Serializer<T> {
        override val defaultValue: T = default

        override suspend fun readFrom(input: InputStream): T = try {
            ProtoBuf.decodeFromByteArray(format, input.readBytes())
        } catch (e: SerializationException) {
            Log.e(tag, "Failed to read $name: $e")
            throw CorruptionException("$name could not be read", e)
        }

        @Suppress("BlockingMethodInNonBlockingContext")
        override suspend fun writeTo(t: T, output: OutputStream) =
            output.write(ProtoBuf.encodeToByteArray(format, t))
    }

    /** Made by [init], so the file is the one of the application it was given. */
    @Volatile
    private var store: DataStore<T>? = null

    private val documents: DataStore<T>
        get() = checkNotNull(store) { "$name is used before init" }

    fun init(app: Application) {
        store = MultiProcessDataStoreFactory.create(
            serializer = serializer,
            produceFile = { app.dataStoreFile(name) },
            corruptionHandler = ReplaceFileCorruptionHandler {
                Log.e(tag, "$name is corrupted: $it")
                default
            }
        )
    }

    /**
     * For a watch that lasts: a read that failed is tried again, later each time, and what was
     * shown last stands meanwhile rather than the default.
     */
    fun dataFlow(): Flow<T> = documents.data
        .retryWhen { cause, attempt ->
            if (cause !is IOException) return@retryWhen false
            Log.w(tag, "Failed to read $name, reading again: ${cause.javaClass.simpleName}")
            delay(rereadPause(attempt))
            true
        }
        .orDefault()

    suspend fun get(): T = documents.data.orDefault().firstOrNull() ?: default

    /** For an answer the default would make up: a document that cannot be read throws. */
    suspend fun getOrThrow(): T = documents.data.first()

    private fun Flow<T>.orDefault(): Flow<T> = catch { e ->
        Log.e(tag, "Failed to read $name: ${e.message}")
        emit(default)
    }

    /** Answers whether the document was written. */
    suspend fun update(change: (T) -> T): Boolean {
        try {
            documents.updateData(change)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.e(tag, "Failed to write $name: ${e.javaClass.simpleName}")
            return false
        }
        return true
    }
}
