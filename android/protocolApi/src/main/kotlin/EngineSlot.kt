package io.verqis.client.protocol

/**
 * The one engine object of a family in this process, created on first use. A test substitutes its
 * own before that use. Afterwards the object stays, as every session of the family shares it.
 */
class EngineSlot<E : TunnelEngine>(private val create: () -> E) {

    @Volatile
    private var engine: E? = null

    fun get(): E = engine ?: synchronized(this) { engine ?: create().also { engine = it } }

    fun substitute(replacement: E) = synchronized(this) {
        check(engine == null) { "The engine was already used; a substitute comes before the first use" }
        engine = replacement
    }
}
