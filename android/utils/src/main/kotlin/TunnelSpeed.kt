package io.verqis.client.util

import android.content.Context
import android.net.TrafficStats
import android.os.Build
import android.os.Process
import android.os.SystemClock
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.roundToLong

private const val DEFAULT_TUNNEL_NAME = "tun0"
private const val MILLIS_PER_SECOND = 1000.0
private val UNIT_STEP = BigDecimal(1024)
private const val RATE_DECIMALS = 2

enum class RateUnit(val symbol: String) {
    BYTES("B/s"),
    KIBIBYTES("KiB/s"),
    MEBIBYTES("MiB/s"),
    GIBIBYTES("GiB/s"),
    TEBIBYTES("TiB/s")
}

/**
 * One direction of a speed. The unit is picked after rounding, so 1 048 575 B/s reads `1 MiB/s`.
 * [value] and [unit] are apart for a caller that localizes them itself.
 */
class Rate internal constructor(val bytesPerSecond: Long) {
    private val scaled: Pair<BigDecimal, RateUnit> by lazy {
        var divisor = BigDecimal.ONE
        var unit = RateUnit.BYTES
        var value = BigDecimal(bytesPerSecond)
        while (unit != RateUnit.TEBIBYTES && value >= UNIT_STEP) {
            divisor = divisor.multiply(UNIT_STEP)
            unit = RateUnit.entries[unit.ordinal + 1]
            value = BigDecimal(bytesPerSecond).divide(divisor, RATE_DECIMALS, RoundingMode.HALF_UP)
        }
        value to unit
    }

    val value: Double get() = scaled.first.toDouble()
    val unit: RateUnit get() = scaled.second

    /** The number with a point whatever the locale, without a trailing `.0`. */
    val text: String by lazy {
        val plain = scaled.first.stripTrailingZeros().toPlainString()
        "$plain ${scaled.second.symbol}"
    }
}

class TunnelSpeed internal constructor(rxBytesPerSecond: Long, txBytesPerSecond: Long) {
    val rx = Rate(rxBytesPerSecond)
    val tx = Rate(txBytesPerSecond)

    companion object {
        /** The value a consumer tells apart as "no traffic". */
        val ZERO = TunnelSpeed(0, 0)
    }
}

internal data class ByteCounts(val rx: Long, val tx: Long) {
    val isUnsupported: Boolean
        get() = rx == TrafficStats.UNSUPPORTED.toLong() || tx == TrafficStats.UNSUPPORTED.toLong()
}

/** Per interface on API 31+, below that only per uid, which counts the engine's outer traffic too. */
class TunnelSpeedMeter internal constructor(
    private val tunnelName: () -> String?,
    private val counters: (String) -> ByteCounts,
    private val now: () -> Long
) {
    constructor(context: Context) : this(
        tunnelName = { context.tunnelInterfaceName() },
        counters = ::systemCounters,
        now = SystemClock::elapsedRealtime
    )

    private var interfaceName = DEFAULT_TUNNEL_NAME
    private var base: ByteCounts? = null
    private var baseAt = 0L

    /** False when the system gives no counters, valid after [reset]. */
    var isSupported = false
        private set

    /** The name is asked for every time: a tunnel is `tun1` after another VPN held `tun0`. */
    fun reset() = reset(tunnelName() ?: DEFAULT_TUNNEL_NAME)

    private fun reset(name: String) {
        interfaceName = name
        val reading = counters(name)
        base = reading
        baseAt = now()
        isSupported = !reading.isUnsupported
    }

    /**
     * Null when the sample is skipped: nothing read yet, no time passed, no counters this time, or the
     * interface was replaced under the session, whose counters start anew.
     */
    fun sample(): TunnelSpeed? {
        val previous = base ?: return null
        val current = tunnelName()
        if (current != null && current != interfaceName) {
            reset(current)
            return null
        }
        val at = now()
        val elapsed = at - baseAt
        if (elapsed <= 0) return null
        val reading = counters(interfaceName)
        if (reading.isUnsupported) return null
        base = reading
        baseAt = at
        val rx = speed(reading.rx - previous.rx, elapsed)
        val tx = speed(reading.tx - previous.tx, elapsed)
        return if (rx == 0L && tx == 0L) TunnelSpeed.ZERO else TunnelSpeed(rx, tx)
    }

    /** A counter that went backwards was recreated: that direction restarts from the new base. */
    private fun speed(delta: Long, elapsedMillis: Long): Long =
        if (delta < 0) 0 else (delta / (elapsedMillis / MILLIS_PER_SECOND)).roundToLong()
}

private fun systemCounters(interfaceName: String): ByteCounts =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        ByteCounts(TrafficStats.getRxBytes(interfaceName), TrafficStats.getTxBytes(interfaceName))
    } else {
        val uid = Process.myUid()
        ByteCounts(TrafficStats.getUidRxBytes(uid), TrafficStats.getUidTxBytes(uid))
    }
