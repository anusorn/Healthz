package com.anusorn.omronbp.core


/** High-level BLE session state shown in the Android UI. */
enum class ConnectionPhase { IDLE, SCANNING, CONNECTING, CONNECTED, RECONNECTING }

/**
 * Backoff and scan-throttle policy for the Android BLE client.
 * Android allows about 5 startScan calls per 30 seconds (SCAN_FAILED_SCANNING_TOO_FREQUENTLY = 6).
 * This class is pure Kotlin so the timing rules can be unit-tested with a fake clock.
 * It never signals "give up": callers always get a delay after which they should try again.
 */
class ReconnectPolicy(private val clockMs: () -> Long = { System.currentTimeMillis() }) {

    /** Named timing constants used by BleClient and the tests. */
    companion object {
        const val SCAN_WINDOW_MS = 30_000L
        const val MAX_SCAN_STARTS = 5
        const val SCAN_WATCHDOG_MS = 25_000L
        const val INITIAL_BACKOFF_MS = 1_000L
        const val MAX_BACKOFF_MS = 16_000L
        const val CONNECT_TIMEOUT_MS = 10_000L
        const val SCAN_FAILED_TOO_FREQUENTLY = 6
        const val GATT_ERROR_133 = 133
    }

    private val scanStarts = ArrayDeque<Long>()
    private var backoffMs = INITIAL_BACKOFF_MS

    /** Current time according to the (possibly fake) clock. */
    fun nowMs(): Long = clockMs()

    /** Drops scan-start timestamps that have left the 30-second window. */
    private fun prune(now: Long = nowMs()) {
        while (scanStarts.isNotEmpty() && now - scanStarts.first() >= SCAN_WINDOW_MS) {
            scanStarts.removeFirst()
        }
    }

    /** Records that a startScan call is about to be issued. */
    fun noteScanStart() {
        val now = nowMs()
        prune(now)
        scanStarts.addLast(now)
    }

    /** Milliseconds to wait before the next startScan, or 0 if one may start now. */
    fun msUntilNextScanAllowed(): Long {
        val now = nowMs()
        prune(now)
        if (scanStarts.size < MAX_SCAN_STARTS) return 0L
        val wait = SCAN_WINDOW_MS - (now - scanStarts.first()) + 200L
        return wait.coerceAtLeast(0L)
    }

    /** True when a still-running scan has been up long enough that it should be restarted. */
    fun shouldRestartScan(scanStartedAtMs: Long): Boolean =
        nowMs() - scanStartedAtMs >= SCAN_WATCHDOG_MS

    /**
     * Delay to use after onScanFailed.
     * Error 6 (too frequent) waits for the 30-second window; other errors use reconnect backoff.
     */
    fun delayForScanFailure(errorCode: Int): Long =
        if (errorCode == SCAN_FAILED_TOO_FREQUENTLY) {
            msUntilNextScanAllowed().coerceAtLeast(SCAN_WINDOW_MS)
        } else {
            nextBackoffMs()
        }

    /** Returns the current reconnect delay and doubles it for next time, capped at [MAX_BACKOFF_MS]. */
    fun nextBackoffMs(): Long {
        val delay = backoffMs
        backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
        return delay
    }

    /** Restores the backoff to 1 second after a successful GATT connection. */
    fun resetBackoff() {
        backoffMs = INITIAL_BACKOFF_MS
    }

    /** Peek at the next backoff without advancing it (useful in tests and status text). */
    fun peekBackoffMs(): Long = backoffMs
}
