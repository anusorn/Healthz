package com.anusorn.omronbp.core

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class ReconnectPolicyTest {
    private var now = 1_000_000L
    private fun policy() = ReconnectPolicy { now }

    @Test fun firstFiveScanStartsAreImmediate() {
        val p = policy()
        repeat(ReconnectPolicy.MAX_SCAN_STARTS) {
            assertEquals(0L, p.msUntilNextScanAllowed(), "start #$it")
            p.noteScanStart()
        }
        assertTrue(p.msUntilNextScanAllowed() > 0L)
    }

    @Test fun sixthScanWaitsUntilWindowElapses() {
        val p = policy()
        repeat(5) { p.noteScanStart(); now += 1_000 }
        // starts at t=0,1,2,3,4 seconds relative to 1_000_000; window ends 30s after first
        val wait = p.msUntilNextScanAllowed()
        assertEquals(ReconnectPolicy.SCAN_WINDOW_MS - 5_000 + 200, wait)
        now += wait
        assertEquals(0L, p.msUntilNextScanAllowed())
    }

    @Test fun windowSlideAllowsAnotherStart() {
        val p = policy()
        repeat(5) { p.noteScanStart() }
        now += ReconnectPolicy.SCAN_WINDOW_MS
        assertEquals(0L, p.msUntilNextScanAllowed())
        p.noteScanStart()
        // four old starts dropped, one new: still under the cap
        assertEquals(0L, p.msUntilNextScanAllowed())
    }

    @Test fun backoffDoublesAndCaps() {
        val p = policy()
        assertEquals(1_000L, p.nextBackoffMs())
        assertEquals(2_000L, p.nextBackoffMs())
        assertEquals(4_000L, p.nextBackoffMs())
        assertEquals(8_000L, p.nextBackoffMs())
        assertEquals(16_000L, p.nextBackoffMs())
        assertEquals(16_000L, p.nextBackoffMs())
        assertEquals(16_000L, p.peekBackoffMs())
    }

    @Test fun resetBackoffStartsOver() {
        val p = policy()
        p.nextBackoffMs(); p.nextBackoffMs(); p.nextBackoffMs()
        p.resetBackoff()
        assertEquals(1_000L, p.peekBackoffMs())
        assertEquals(1_000L, p.nextBackoffMs())
    }

    @Test fun scanFailureSixWaitsAtLeastThirtySeconds() {
        val p = policy()
        p.noteScanStart()
        val delay = p.delayForScanFailure(ReconnectPolicy.SCAN_FAILED_TOO_FREQUENTLY)
        assertTrue(delay >= ReconnectPolicy.SCAN_WINDOW_MS, "delay=$delay")
    }

    @Test fun otherScanFailuresUseBackoff() {
        val p = policy()
        assertEquals(1_000L, p.delayForScanFailure(3))
        assertEquals(2_000L, p.delayForScanFailure(1))
    }

    @Test fun watchdogTriggersAfterTwentyFiveSeconds() {
        val p = policy()
        val started = now
        assertFalse(p.shouldRestartScan(started))
        now += ReconnectPolicy.SCAN_WATCHDOG_MS - 1
        assertFalse(p.shouldRestartScan(started))
        now += 1
        assertTrue(p.shouldRestartScan(started))
    }

    @Test fun neverReturnsNegativeDelay() {
        val p = policy()
        now += 100_000
        assertEquals(0L, p.msUntilNextScanAllowed())
        assertTrue(p.nextBackoffMs() >= 0)
        assertTrue(p.delayForScanFailure(6) >= 0)
    }
}
