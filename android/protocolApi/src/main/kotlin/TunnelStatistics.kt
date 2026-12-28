package io.verqis.client.protocol

import android.os.Bundle
import org.json.JSONObject

/**
 * A snapshot of a session's counters, all cumulative and non-negative. The words and codes are the
 * engines' and Dart's, carried as they are. Built through [settled], a snapshot where nothing
 * happened is [EMPTY] whole.
 */
data class TunnelStatistics(
    val rxBytes: Long = 0,
    val txBytes: Long = 0,
    /** Through a protected socket past the peer, never added to the tunnel's. */
    val bypassRxBytes: Long = 0,
    val bypassTxBytes: Long = 0,
    /** Of [rxBytes] and [txBytes], what went by other servers than the session's. */
    val selectorRxBytes: Long = 0,
    val selectorTxBytes: Long = 0,
    /** Unix seconds, 0 for none. */
    val lastHandshakeSeconds: Long = 0,
    val nameSource: String = "",
    /** One name per line, as [stalledNames]: the only fields with names in them. */
    val autoBypassNames: String = "",
    val stalledNames: String = "",
    val slowFlows: Long = 0,
    val unnamedFlows: Long = 0,
    val crowdedFlows: Long = 0,
    val unsolicitedFlows: Long = 0,
    val unopenedFlows: Long = 0,
    val resetFlows: Long = 0,
    val silentFlows: Long = 0,
    val frozenFlows: Long = 0,
    val injectedFlows: Long = 0,
    val hopPort: Int = 0,
    val hops: Long = 0,
    val hopReverts: Long = 0,
    val hopRejected: Long = 0,
    val channels: Int = 0,
    val secondChannelMetered: Boolean = false,
    /** Per channel, not added to the totals: with two links a datagram goes over both. */
    val primaryChannelSentBytes: Long = 0,
    val primaryChannelReceivedBytes: Long = 0,
    val secondChannelSentBytes: Long = 0,
    val secondChannelReceivedBytes: Long = 0,
    val secondChannelFailures: Long = 0,
    /** Unix milliseconds, 0 for nothing yet. */
    val secondChannelLastReceivedMillis: Long = 0,
    val channelRebuilds: Long = 0,
    val brokenChannels: Int = 0,
    val secondChannel: String = "",
    /** Kept by the service, not the engine. */
    val secondChannelHeldMillis: Long = 0,
    val interfaceMtu: Int = 0,
    val soleInterfaceMtu: Int = 0,
    /** Already taken out of the session totals, or the speed on screen would measure the generator. */
    val coverBytes: Long = 0,
    val coverAnswering: Int = 0,
    val postQuantum: Int = 0,
    val resolverQueries: Long = 0,
    val resolverBypassed: Long = 0,
    val resolverFailed: Long = 0,
    val resolverSpare: Long = 0,
    /** Names that ended in SERVFAIL or REFUSED, apart from [resolverFailed], which had no answer. */
    val resolverServerFailures: Long = 0,
    val resolverRefusals: Long = 0,
    val dpiTreated: Long = 0,
    val dpiShort: Long = 0,
    val dpiLastShort: String = "",
    /** A JSON list, counts only. */
    val dpiStages: String = "",
    val strictSplit: String = "",
    val appBlock: String = "",
    /** A JSON object of package to refused flows, empty when there are none. */
    val appBlockRefused: String = "",
    val strictSplitRefused: Long = 0,
    /** The service's own: never leaves its process. */
    val deliveredBytes: Long = 0,
    val answerWindowSeconds: Int = 0,
    val meteredSecondChannelBytes: Long = 0,
    /** The network handle [secondChannel] is about, 0 for none. */
    val secondChannelLink: Long = 0,
    /** When the service read it, [android.os.SystemClock.elapsedRealtime]. Not counted, an empty snapshot drops it. */
    val sampledAtMillis: Long = 0
) {
    /**
     * Every counted field is zero. Not counted is what any live session has non-zero, a channel
     * and a size, and the words and moments that say nothing happened: a new counter is counted
     * unless it is non-zero for every live session.
     */
    val isEmpty: Boolean
        get() = rxBytes == 0L && txBytes == 0L && bypassRxBytes == 0L && bypassTxBytes == 0L &&
            lastHandshakeSeconds == 0L &&
            slowFlows == 0L && unnamedFlows == 0L && crowdedFlows == 0L && unsolicitedFlows == 0L && hopPort == 0 &&
            unopenedFlows == 0L && resetFlows == 0L && silentFlows == 0L && frozenFlows == 0L && injectedFlows == 0L &&
            hops == 0L && hopReverts == 0L && hopRejected == 0L &&
            primaryChannelSentBytes == 0L && primaryChannelReceivedBytes == 0L &&
            secondChannelSentBytes == 0L && secondChannelReceivedBytes == 0L &&
            secondChannelFailures == 0L && channelRebuilds == 0L && brokenChannels == 0 &&
            coverBytes == 0L && coverAnswering == 0 && postQuantum == 0 &&
            resolverQueries == 0L && resolverBypassed == 0L && resolverFailed == 0L && resolverSpare == 0L &&
            resolverServerFailures == 0L && resolverRefusals == 0L &&
            dpiTreated == 0L && dpiShort == 0L && deliveredBytes == 0L && meteredSecondChannelBytes == 0L &&
            strictSplitRefused == 0L &&
            autoBypassNames.isEmpty() && stalledNames.isEmpty() && appBlockRefused.isEmpty() && dpiStages.isEmpty()

    /** What says whether the session's own server answers. */
    val ownRxBytes: Long get() = rxBytes - selectorRxBytes
    val ownTxBytes: Long get() = maxOf(0L, txBytes - selectorTxBytes)

    /** This snapshot, or [EMPTY] whole where nothing happened. */
    fun settled(): TunnelStatistics = if (isEmpty) EMPTY else this

    /** By the keys Dart reads, in their order, the service's own fields stay behind. */
    fun toMap(): Map<String, Any> = FIELDS.associateTo(linkedMapOf()) { field ->
        field.key to when (field) {
            is StatisticsField.Wide -> field.of(this)
            is StatisticsField.Narrow -> field.of(this)
            is StatisticsField.Flag -> field.of(this)
            is StatisticsField.Text -> field.of(this)
        }
    }

    /** The same keys as [toMap]: one list for the screen's process and for Dart. */
    fun toBundle(): Bundle = Bundle().also { bundle ->
        for (field in FIELDS) {
            when (field) {
                is StatisticsField.Wide -> bundle.putLong(field.key, field.of(this))
                is StatisticsField.Narrow -> bundle.putInt(field.key, field.of(this))
                is StatisticsField.Flag -> bundle.putBoolean(field.key, field.of(this))
                is StatisticsField.Text -> bundle.putString(field.key, field.of(this))
            }
        }
    }

    companion object {
        val EMPTY = TunnelStatistics()

        private val RX_BYTES = StatisticsField.Wide("rxBytes") { it.rxBytes }
        private val TX_BYTES = StatisticsField.Wide("txBytes") { it.txBytes }
        private val BYPASS_RX_BYTES = StatisticsField.Wide("bypassRxBytes") { it.bypassRxBytes }
        private val BYPASS_TX_BYTES = StatisticsField.Wide("bypassTxBytes") { it.bypassTxBytes }
        private val SELECTOR_RX_BYTES = StatisticsField.Wide("selectorRxBytes") { it.selectorRxBytes }
        private val SELECTOR_TX_BYTES = StatisticsField.Wide("selectorTxBytes") { it.selectorTxBytes }
        private val LAST_HANDSHAKE_SECONDS = StatisticsField.Wide("lastHandshakeSeconds") { it.lastHandshakeSeconds }
        private val NAME_SOURCE = StatisticsField.Text("nameSource") { it.nameSource }
        private val AUTO_BYPASS_NAMES = StatisticsField.Text("autoBypassNames") { it.autoBypassNames }
        private val STALLED_NAMES = StatisticsField.Text("stalledNames") { it.stalledNames }
        private val SLOW_FLOWS = StatisticsField.Wide("slowFlows") { it.slowFlows }
        private val UNNAMED_FLOWS = StatisticsField.Wide("unnamedFlows") { it.unnamedFlows }
        private val CROWDED_FLOWS = StatisticsField.Wide("crowdedFlows") { it.crowdedFlows }
        private val UNSOLICITED_FLOWS = StatisticsField.Wide("unsolicitedFlows") { it.unsolicitedFlows }
        private val UNOPENED_FLOWS = StatisticsField.Wide("unopenedFlows") { it.unopenedFlows }
        private val RESET_FLOWS = StatisticsField.Wide("resetFlows") { it.resetFlows }
        private val SILENT_FLOWS = StatisticsField.Wide("silentFlows") { it.silentFlows }
        private val FROZEN_FLOWS = StatisticsField.Wide("frozenFlows") { it.frozenFlows }
        private val INJECTED_FLOWS = StatisticsField.Wide("injectedFlows") { it.injectedFlows }
        private val HOP_PORT = StatisticsField.Narrow("hopPort") { it.hopPort }
        private val HOPS = StatisticsField.Wide("hops") { it.hops }
        private val HOP_REVERTS = StatisticsField.Wide("hopReverts") { it.hopReverts }
        private val HOP_REJECTED = StatisticsField.Wide("hopRejected") { it.hopRejected }
        private val CHANNELS = StatisticsField.Narrow("channels") { it.channels }
        private val SECOND_CHANNEL_METERED = StatisticsField.Flag("secondChannelMetered") { it.secondChannelMetered }
        private val PRIMARY_CHANNEL_SENT_BYTES =
            StatisticsField.Wide("primaryChannelSentBytes") { it.primaryChannelSentBytes }
        private val PRIMARY_CHANNEL_RECEIVED_BYTES =
            StatisticsField.Wide("primaryChannelReceivedBytes") { it.primaryChannelReceivedBytes }
        private val SECOND_CHANNEL_SENT_BYTES = StatisticsField.Wide("secondChannelSentBytes") { it.secondChannelSentBytes }
        private val SECOND_CHANNEL_RECEIVED_BYTES =
            StatisticsField.Wide("secondChannelReceivedBytes") { it.secondChannelReceivedBytes }
        private val SECOND_CHANNEL_FAILURES = StatisticsField.Wide("secondChannelFailures") { it.secondChannelFailures }
        private val SECOND_CHANNEL_LAST_RECEIVED_MILLIS =
            StatisticsField.Wide("secondChannelLastReceivedMillis") { it.secondChannelLastReceivedMillis }
        private val CHANNEL_REBUILDS = StatisticsField.Wide("channelRebuilds") { it.channelRebuilds }
        private val BROKEN_CHANNELS = StatisticsField.Narrow("brokenChannels") { it.brokenChannels }
        private val SECOND_CHANNEL = StatisticsField.Text("secondChannel") { it.secondChannel }
        private val SECOND_CHANNEL_HELD_MILLIS = StatisticsField.Wide("secondChannelHeldMillis") { it.secondChannelHeldMillis }
        private val INTERFACE_MTU = StatisticsField.Narrow("interfaceMtu") { it.interfaceMtu }
        private val SOLE_INTERFACE_MTU = StatisticsField.Narrow("soleInterfaceMtu") { it.soleInterfaceMtu }
        private val COVER_BYTES = StatisticsField.Wide("coverBytes") { it.coverBytes }
        private val COVER_ANSWERING = StatisticsField.Narrow("coverAnswering") { it.coverAnswering }
        private val POST_QUANTUM = StatisticsField.Narrow("postQuantum") { it.postQuantum }
        private val RESOLVER_QUERIES = StatisticsField.Wide("resolverQueries") { it.resolverQueries }
        private val RESOLVER_BYPASSED = StatisticsField.Wide("resolverBypassed") { it.resolverBypassed }
        private val RESOLVER_FAILED = StatisticsField.Wide("resolverFailed") { it.resolverFailed }
        private val RESOLVER_SPARE = StatisticsField.Wide("resolverSpare") { it.resolverSpare }
        private val RESOLVER_SERVER_FAILURES = StatisticsField.Wide("resolverServerFailures") { it.resolverServerFailures }
        private val RESOLVER_REFUSALS = StatisticsField.Wide("resolverRefusals") { it.resolverRefusals }
        private val DPI_TREATED = StatisticsField.Wide("dpiTreated") { it.dpiTreated }
        private val DPI_SHORT = StatisticsField.Wide("dpiShort") { it.dpiShort }
        private val DPI_LAST_SHORT = StatisticsField.Text("dpiLastShort") { it.dpiLastShort }
        private val DPI_STAGES = StatisticsField.Text("dpiStages") { it.dpiStages }
        private val STRICT_SPLIT = StatisticsField.Text("strictSplit") { it.strictSplit }
        private val APP_BLOCK = StatisticsField.Text("appBlock") { it.appBlock }
        private val APP_BLOCK_REFUSED = StatisticsField.Text("appBlockRefused") { it.appBlockRefused }
        private val STRICT_SPLIT_REFUSED = StatisticsField.Wide("strictSplitRefused") { it.strictSplitRefused }
        private val SAMPLED_AT_MILLIS = StatisticsField.Wide("sampledAtMillis") { it.sampledAtMillis }

        /** The order Dart's fixture is written in. */
        val FIELDS: List<StatisticsField> = listOf(
            RX_BYTES, TX_BYTES, BYPASS_RX_BYTES, BYPASS_TX_BYTES, SELECTOR_RX_BYTES, SELECTOR_TX_BYTES,
            LAST_HANDSHAKE_SECONDS, NAME_SOURCE,
            AUTO_BYPASS_NAMES, STALLED_NAMES, SLOW_FLOWS, UNNAMED_FLOWS, CROWDED_FLOWS, UNSOLICITED_FLOWS, UNOPENED_FLOWS,
            RESET_FLOWS, SILENT_FLOWS, FROZEN_FLOWS, INJECTED_FLOWS, HOP_PORT, HOPS, HOP_REVERTS, HOP_REJECTED,
            CHANNELS, SECOND_CHANNEL_METERED, PRIMARY_CHANNEL_SENT_BYTES, PRIMARY_CHANNEL_RECEIVED_BYTES,
            SECOND_CHANNEL_SENT_BYTES, SECOND_CHANNEL_RECEIVED_BYTES, SECOND_CHANNEL_FAILURES,
            SECOND_CHANNEL_LAST_RECEIVED_MILLIS, CHANNEL_REBUILDS, BROKEN_CHANNELS, SECOND_CHANNEL,
            SECOND_CHANNEL_HELD_MILLIS, INTERFACE_MTU, SOLE_INTERFACE_MTU, COVER_BYTES, COVER_ANSWERING,
            POST_QUANTUM, RESOLVER_QUERIES, RESOLVER_BYPASSED, RESOLVER_FAILED, RESOLVER_SPARE,
            RESOLVER_SERVER_FAILURES, RESOLVER_REFUSALS, DPI_TREATED, DPI_SHORT, DPI_LAST_SHORT, DPI_STAGES,
            STRICT_SPLIT, APP_BLOCK, APP_BLOCK_REFUSED, STRICT_SPLIT_REFUSED, SAMPLED_AT_MILLIS
        )

        /** An absent key reads as zero, false or empty, and the snapshot is then settled again. */
        fun of(bundle: Bundle): TunnelStatistics {
            fun read(field: StatisticsField.Wide) = bundle.getLong(field.key, 0L)
            fun read(field: StatisticsField.Narrow) = bundle.getInt(field.key, 0)
            fun read(field: StatisticsField.Flag) = bundle.getBoolean(field.key, false)
            fun read(field: StatisticsField.Text) = bundle.getString(field.key).orEmpty()
            return TunnelStatistics(
                rxBytes = read(RX_BYTES),
                txBytes = read(TX_BYTES),
                bypassRxBytes = read(BYPASS_RX_BYTES),
                bypassTxBytes = read(BYPASS_TX_BYTES),
                selectorRxBytes = read(SELECTOR_RX_BYTES),
                selectorTxBytes = read(SELECTOR_TX_BYTES),
                lastHandshakeSeconds = read(LAST_HANDSHAKE_SECONDS),
                nameSource = read(NAME_SOURCE),
                autoBypassNames = read(AUTO_BYPASS_NAMES),
                stalledNames = read(STALLED_NAMES),
                slowFlows = read(SLOW_FLOWS),
                unnamedFlows = read(UNNAMED_FLOWS),
                crowdedFlows = read(CROWDED_FLOWS),
                unsolicitedFlows = read(UNSOLICITED_FLOWS),
                unopenedFlows = read(UNOPENED_FLOWS),
                resetFlows = read(RESET_FLOWS),
                silentFlows = read(SILENT_FLOWS),
                frozenFlows = read(FROZEN_FLOWS),
                injectedFlows = read(INJECTED_FLOWS),
                hopPort = read(HOP_PORT),
                hops = read(HOPS),
                hopReverts = read(HOP_REVERTS),
                hopRejected = read(HOP_REJECTED),
                channels = read(CHANNELS),
                secondChannelMetered = read(SECOND_CHANNEL_METERED),
                primaryChannelSentBytes = read(PRIMARY_CHANNEL_SENT_BYTES),
                primaryChannelReceivedBytes = read(PRIMARY_CHANNEL_RECEIVED_BYTES),
                secondChannelSentBytes = read(SECOND_CHANNEL_SENT_BYTES),
                secondChannelReceivedBytes = read(SECOND_CHANNEL_RECEIVED_BYTES),
                secondChannelFailures = read(SECOND_CHANNEL_FAILURES),
                secondChannelLastReceivedMillis = read(SECOND_CHANNEL_LAST_RECEIVED_MILLIS),
                channelRebuilds = read(CHANNEL_REBUILDS),
                brokenChannels = read(BROKEN_CHANNELS),
                secondChannel = read(SECOND_CHANNEL),
                secondChannelHeldMillis = read(SECOND_CHANNEL_HELD_MILLIS),
                interfaceMtu = read(INTERFACE_MTU),
                soleInterfaceMtu = read(SOLE_INTERFACE_MTU),
                coverBytes = read(COVER_BYTES),
                coverAnswering = read(COVER_ANSWERING),
                postQuantum = read(POST_QUANTUM),
                resolverQueries = read(RESOLVER_QUERIES),
                resolverBypassed = read(RESOLVER_BYPASSED),
                resolverFailed = read(RESOLVER_FAILED),
                resolverSpare = read(RESOLVER_SPARE),
                resolverServerFailures = read(RESOLVER_SERVER_FAILURES),
                resolverRefusals = read(RESOLVER_REFUSALS),
                dpiTreated = read(DPI_TREATED),
                dpiShort = read(DPI_SHORT),
                dpiLastShort = read(DPI_LAST_SHORT),
                dpiStages = read(DPI_STAGES),
                strictSplit = read(STRICT_SPLIT),
                appBlock = read(APP_BLOCK),
                appBlockRefused = read(APP_BLOCK_REFUSED),
                strictSplitRefused = read(STRICT_SPLIT_REFUSED),
                sampledAtMillis = read(SAMPLED_AT_MILLIS)
            ).settled()
        }
    }
}

/** One transferred field, typed as it travels: a value of another type cannot be put. */
sealed class StatisticsField(val key: String) {
    class Wide(key: String, val of: (TunnelStatistics) -> Long) : StatisticsField(key)
    class Narrow(key: String, val of: (TunnelStatistics) -> Int) : StatisticsField(key)
    class Flag(key: String, val of: (TunnelStatistics) -> Boolean) : StatisticsField(key)
    class Text(key: String, val of: (TunnelStatistics) -> String) : StatisticsField(key)
}

/** The refusals of the flow owner guard as a snapshot reports them. */
fun TunnelStatistics.withRefusals(refusals: OwnerRefusals): TunnelStatistics {
    val blocked = refusals.blockedNow()
    val blind = strictSplit == StrictSplitState.ACTIVE.wire && refusals.ownersUnnamed()
    return copy(
        strictSplit = if (blind) StrictSplitState.BLIND.wire else strictSplit,
        appBlockRefused = if (blocked.isEmpty()) "" else JSONObject(blocked).toString(),
        strictSplitRefused = refusals.strictSplitNow()
    )
}
