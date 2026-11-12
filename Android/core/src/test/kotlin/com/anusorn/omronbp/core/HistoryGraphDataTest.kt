package com.anusorn.omronbp.core

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import java.time.ZoneOffset

class HistoryGraphDataTest {
    init { BPDate.zone = ZoneOffset.ofHours(7) }

    private fun r(at: String, sys: Double?, dia: Double?, pulse: Double?) =
        GraphReading(at, sys, dia, pulse)

    @Test fun emptyInput() {
        val m = HistoryGraphData.build(listOf())
        assertTrue(m.isEmpty)
        assertTrue(m.points.isEmpty())
    }

    @Test fun sortsOldestToNewest() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 130.0, 85.0, 70.0),
            r("2026-11-10T08:00:00+07:00", 118.0, 76.0, 64.0),
            r("2026-11-11T09:30:00+07:00", 122.0, 80.0, 68.0),
        ))
        assertEquals(3, m.points.size)
        assertEquals(listOf(118.0, 122.0, 130.0), m.points.map { it.systolic })
        assertEquals("10/11/26\n08:00", m.points.first().xLabel)
        assertEquals("12/11/26\n10:00", m.points.last().xLabel)
    }

    @Test fun dropsUnparseableAndEmptyRows() {
        val m = HistoryGraphData.build(listOf(
            r("not-a-date", 120.0, 80.0, 70.0),
            r("2026-11-12T10:00:00+07:00", null, null, null),
            r("2026-11-12T11:00:00+07:00", 125.0, null, null),
        ))
        assertEquals(1, m.points.size)
        assertEquals(125.0, m.points[0].systolic)
        assertNull(m.points[0].diastolic)
        assertNull(m.points[0].pulse)
    }

    @Test fun yAxisIncludesReferenceLinesAndPadding() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 118.0, 76.0, 64.0),
        ))
        // min includes 64-10 and 80, floored to 10s; max includes 120+10
        assertEquals(50.0, m.yMin)
        assertEquals(130.0, m.yMax)
    }

    @Test fun yAxisStretchesForHighReadings() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 180.0, 110.0, 95.0),
        ))
        assertEquals(70.0, m.yMin) // 80 - 10
        assertEquals(190.0, m.yMax) // 180 + 10
    }

    @Test fun legacyDateFormatIsAccepted() {
        val m = HistoryGraphData.build(listOf(r("2026-11-02 22:51:00", 120.0, 80.0, 72.0)))
        assertEquals(1, m.points.size)
        assertEquals("02/11/26\n22:51", m.points[0].xLabel)
        assertEquals(72.0, m.points[0].pulse)
    }
}
