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
        assertTrue(m.days.isEmpty())
        assertEquals(0.0, m.xMax)
    }

    @Test fun sortsOldestToNewestAndUsesTimeLabels() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 130.0, 85.0, 70.0),
            r("2026-11-10T08:00:00+07:00", 118.0, 76.0, 64.0),
            r("2026-11-11T09:30:00+07:00", 122.0, 80.0, 68.0),
        ))
        assertEquals(3, m.points.size)
        assertEquals(listOf(118.0, 122.0, 130.0), m.points.map { it.systolic })
        assertEquals(listOf("08:00", "09:30", "10:00"), m.points.map { it.timeLabel })
    }

    @Test fun keepsEmptyDaysSoEveryDayHasTheSameWidth() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-10T21:46:00+07:00", 146.0, 90.0, 60.0),
            r("2026-11-12T06:05:00+07:00", 137.0, 80.0, 70.0),
        ))
        assertEquals(3, m.days.size)
        assertEquals(listOf("10/11/2026", "11/11/2026", "12/11/2026"), m.days.map { it.dateLabel })
        assertEquals(listOf(0.0, 1.0, 2.0), m.days.map { it.xStart })
        assertEquals(3.0, m.xMax)
        // Index-based: each is the only (1st) reading of its day, so it sits at the day's left edge (+ padding on screen).
        assertEquals(0.0, m.points[0].x, 1e-9)
        assertEquals(2.0, m.points[1].x, 1e-9)
        assertEquals(listOf(1, 0, 1), m.days.map { it.count })
        assertEquals("21:46", m.points[0].timeLabel)
        assertEquals("06:05", m.points[1].timeLabel)
    }

    @Test fun singleDayOccupiesUnitWidth() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T00:00:00+07:00", 120.0, 80.0, 70.0),
            r("2026-11-12T12:00:00+07:00", 118.0, 76.0, 64.0),
        ))
        assertEquals(1, m.days.size)
        assertEquals(1.0, m.xMax)
        assertEquals(0.0, m.points[0].x, 1e-9)
        assertEquals(0.5, m.points[1].x, 1e-9)    // 2nd of 2 readings, even though 12:00 is mid-day too
    }

    @Test fun xIsByReadingIndexNotClockTime() {
        // The caller's sample day: 08:00, 08:30, 09:00, 16:00, 19:00, 21:00 -> evenly spaced by order.
        val times = listOf("08:00", "08:30", "09:00", "16:00", "19:00", "21:00")
        val m = HistoryGraphData.build(times.reversed().map { r("2026-11-20T$it:00+07:00", 120.0, 80.0, 70.0) })
        assertEquals(times, m.points.map { it.timeLabel })
        assertEquals((0 until 6).toList(), m.points.map { it.slot })
        assertTrue(m.points.all { it.dayCount == 6 && it.dayIndex == 0 })
        val gaps = m.points.zipWithNext { a, b -> b.x - a.x }
        gaps.forEach { assertEquals(1.0 / 6, it, 1e-9) }   // 08:00->08:30 is as wide as 09:00->16:00
        assertEquals(6, m.days.single().count)
    }

    @Test fun indexRestartsEachDay() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-19T07:00:00+07:00", 120.0, 80.0, 70.0),
            r("2026-11-19T22:00:00+07:00", 121.0, 81.0, 71.0),
            r("2026-11-20T06:00:00+07:00", 122.0, 82.0, 72.0),
        ))
        assertEquals(listOf(0, 1, 0), m.points.map { it.slot })
        assertEquals(listOf(0, 0, 1), m.points.map { it.dayIndex })
        listOf(0.0, 0.5, 1.0).zip(m.points).forEach { (e, p) -> assertEquals(e, p.x, 1e-9) }
    }

    @Test fun pointPxUsesPaddingAndLeavesOneStepAfterLastReading() {
        // Day 0..400 px, 16 px pad, 6 readings: step = (400 - 16) / 6 = 64.
        val xs = (0 until 6).map { HistoryGraphData.pointPx(0f, 400f, it, 6, 16f) }
        assertEquals(listOf(16f, 80f, 144f, 208f, 272f, 336f), xs)
        assertEquals(64f, HistoryGraphData.stepPx(400f, 6, 16f), 1e-4f)
        assertEquals(400f - 336f, HistoryGraphData.stepPx(400f, 6, 16f), 1e-4f)   // one empty step remains
        // Second day starts at its own left edge.
        assertEquals(416f, HistoryGraphData.pointPx(400f, 400f, 0, 3, 16f), 1e-4f)
        // A single reading sits right after the padding.
        assertEquals(16f, HistoryGraphData.pointPx(0f, 400f, 0, 1, 16f), 1e-4f)
        // Very narrow (zoomed-out) day: padding is capped at a quarter of the day.
        assertEquals(10f, HistoryGraphData.pointPx(0f, 40f, 0, 3, 16f), 1e-4f)
        assertEquals(10f, HistoryGraphData.stepPx(40f, 3, 16f), 1e-4f)
    }

    @Test fun twelveReadingsStillFitInsideTheDay() {
        val readings = (0 until 12).map { r("2026-11-20T%02d:00:00+07:00".format(8 + it), 120.0, 80.0, 70.0) }
        val m = HistoryGraphData.build(readings)
        assertEquals(12, m.days.single().count)
        val xs = m.points.map { HistoryGraphData.pointPx(0f, 300f, it.slot, it.dayCount, 16f) }
        assertTrue(xs.zipWithNext().all { (a, b) -> b > a })
        assertTrue(xs.all { it >= 16f && it < 300f })
    }

    @Test fun labelAndConnectorValues() {
        val m = HistoryGraphData.build(listOf(r("2026-11-20T08:00:00+07:00", 135.0, 85.0, 140.0)))
        val p = m.points.single()
        assertEquals(135.0, p.labelValue)    // label sits above SYS
        assertEquals(140.0, p.topValue)      // grey connector spans the highest...
        assertEquals(85.0, p.bottomValue)    // ...to the lowest value
        assertEquals("08:00", p.timeLabel)
        val noSys = GraphPoint(p.measuredAt, null, 80.0, 70.0, "08:00", 0.0)
        assertEquals(80.0, noSys.labelValue)
        assertNull(GraphPoint(p.measuredAt, null, null, null, "08:00", 0.0).topValue)
    }

    @Test fun labelOrientationDependsOnStepWidth() {
        assertTrue(HistoryGraphData.labelsFitHorizontally(40f, 30f))
        assertFalse(HistoryGraphData.labelsFitHorizontally(20f, 30f))
        assertFalse(HistoryGraphData.labelsFitHorizontally(32f, 30f))   // needs padding too
    }

    @Test fun pickTimeLabelsSkipsCollisionsAndZoomRevealsThem() {
        val xs = listOf(0f, 8f, 25f, 80f)
        assertEquals(listOf(true, false, true, true), HistoryGraphData.pickTimeLabels(xs, 12f))
        // Pinch-zoom stretches the same points so the skipped label (at 8) now fits.
        val zoomed = xs.map { it * 4f }
        assertEquals(listOf(true, true, true, true), HistoryGraphData.pickTimeLabels(zoomed, 12f))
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
        assertEquals("11:00", m.points[0].timeLabel)
    }

    @Test fun yAxisIncludesReferenceLinesAndPadding() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 118.0, 76.0, 64.0),
        ))
        assertEquals(50.0, m.yMin)
        assertEquals(130.0, m.yMax)
    }

    @Test fun yAxisStretchesForHighReadings() {
        val m = HistoryGraphData.build(listOf(
            r("2026-11-12T10:00:00+07:00", 180.0, 110.0, 95.0),
        ))
        assertEquals(70.0, m.yMin)
        assertEquals(190.0, m.yMax)
    }

    @Test fun legacyDateFormatIsAccepted() {
        val m = HistoryGraphData.build(listOf(r("2026-11-02 22:51:00", 120.0, 80.0, 72.0)))
        assertEquals(1, m.points.size)
        assertEquals("22:51", m.points[0].timeLabel)
        assertEquals("02/11/2026", m.days.single().dateLabel)
        assertEquals(72.0, m.points[0].pulse)
    }
}

class DeviceIdentityTest {
    @Test fun modelFromAdvertisedName() {
        assertEquals("HEM-7600T", DeviceInfo.modelFromAdvertisedName("BLESmart_HEM7600T-EMU"))
        assertEquals("HEM-7600T", DeviceInfo.modelFromAdvertisedName("HEM-7600T"))
        assertEquals("HEM-7600T", DeviceInfo.modelFromAdvertisedName("hem7600t"))
        assertNull(DeviceInfo.modelFromAdvertisedName("BLESmart_000016A0"))
        assertNull(DeviceInfo.modelFromAdvertisedName(null))
        assertNull(DeviceInfo.modelFromAdvertisedName("  "))
    }

    @Test fun resolvePrefersGattModelThenName() {
        val fromGatt = DeviceInfo.resolve("BLESmart_0001", "HEM-7600T", "AA:BB")
        assertEquals("HEM-7600T", fromGatt.model)
        assertEquals("BLESmart_0001", fromGatt.name)
        assertEquals("AA:BB", fromGatt.address)
        assertEquals("HEM-7600T · BLESmart_0001", fromGatt.label)

        val fromName = DeviceInfo.resolve("BLESmart_HEM7600T-EMU", null, "CC:DD")
        assertEquals("HEM-7600T", fromName.model)
        assertTrue(fromName.label.contains("HEM-7600T"))

        val unknown = DeviceInfo.resolve(null, null, null)
        assertEquals(DeviceInfo.UNKNOWN, unknown.label)
        assertNull(unknown.model)
        assertNull(unknown.address)
    }

    @Test fun migrationSqlAddsColumnsAndUniqueIndexWithoutDroppingTable() {
        val sql = ReadingMigrations.SQL_1_2.joinToString("\n")
        assertEquals(1, ReadingMigrations.FROM)
        assertEquals(2, ReadingMigrations.TO)
        assertTrue(sql.contains("ADD COLUMN deviceName"))
        assertTrue(sql.contains("ADD COLUMN deviceModel"))
        assertTrue(sql.contains("ADD COLUMN deviceAddress"))
        assertTrue(sql.contains("DROP INDEX IF EXISTS"))
        assertTrue(sql.contains(ReadingMigrations.NEW_INDEX))
        assertTrue(sql.contains("deviceAddress"))
        assertFalse(sql.contains("DROP TABLE", ignoreCase = true))
        assertFalse(sql.contains("fallbackToDestructive", ignoreCase = true))
    }
}


class GraphViewportTest {
    @Test fun defaultAndPresets() {
        assertEquals(2.0, GraphViewport.DEFAULT_SPAN_DAYS)
        assertEquals(1.0, GraphViewport.PRESET_DAY)
        assertEquals(2.0, GraphViewport.PRESET_TWO_DAYS)
        assertEquals(7.0, GraphViewport.PRESET_WEEK)
        assertEquals(0.5, GraphViewport.MIN_SPAN_DAYS, 1e-12)
        assertEquals(7.0, GraphViewport.MAX_SPAN_DAYS)
    }

    @Test fun clampSpan() {
        assertEquals(GraphViewport.MIN_SPAN_DAYS, GraphViewport.clampSpan(0.0), 1e-12)
        assertEquals(GraphViewport.MAX_SPAN_DAYS, GraphViewport.clampSpan(30.0), 1e-12)
        assertEquals(2.0, GraphViewport.clampSpan(2.0), 1e-12)
    }

    @Test fun applyZoomNarrowsAndWidensThenClamps() {
        assertEquals(1.0, GraphViewport.applyZoom(2.0, 2.0), 1e-12)       // pinch in
        assertEquals(4.0, GraphViewport.applyZoom(2.0, 0.5), 1e-12)       // pinch out
        assertEquals(GraphViewport.MIN_SPAN_DAYS, GraphViewport.applyZoom(2.0, 100.0), 1e-12)
        assertEquals(GraphViewport.MAX_SPAN_DAYS, GraphViewport.applyZoom(2.0, 0.01), 1e-12)
        assertEquals(2.0, GraphViewport.applyZoom(2.0, 0.0), 1e-12)        // invalid factor ignored
    }

    @Test fun twoDayViewportGivesHalfWidthDays() {
        // A 400 px wide view showing 2 days: each calendar day is 200 px.
        assertEquals(200.0, GraphViewport.dayWidthPx(400.0, 2.0), 1e-12)
        assertEquals(400.0, GraphViewport.dayWidthPx(400.0, 1.0), 1e-12)
        assertEquals(400.0 / 7.0, GraphViewport.dayWidthPx(400.0, 7.0), 1e-12)
    }

    @Test fun scrollToEndPutsLatestDayAtRightEdge() {
        // 3 days at 2-day zoom: content is 1.5 viewports, scroll so the last day is at the right.
        val viewport = 400.0
        val dayWidth = GraphViewport.dayWidthPx(viewport, 2.0)
        val content = dayWidth * 3
        assertEquals(200.0, GraphViewport.scrollToEnd(content, viewport), 1e-12)
        // Content narrower than the viewport: no scroll (layout right-aligns).
        assertEquals(0.0, GraphViewport.scrollToEnd(dayWidth * 1, viewport), 1e-12)
    }

    @Test fun scrollAfterZoomKeepsTheFocusPoint() {
        val viewport = 400.0
        val oldSpan = 2.0
        val newSpan = 1.0
        val oldDw = GraphViewport.dayWidthPx(viewport, oldSpan)
        val newDw = GraphViewport.dayWidthPx(viewport, newSpan)
        val nDays = 3
        val oldScroll = GraphViewport.scrollToEnd(oldDw * nDays, viewport)
        // Focus at the right edge (latest moment). After zooming in, stay at the end.
        val scrolled = GraphViewport.scrollAfterZoom(
            oldDw, newDw, oldScroll, viewport, newDw * nDays, viewport,
        )
        assertEquals(GraphViewport.scrollToEnd(newDw * nDays, viewport), scrolled, 1e-9)
        // Focus at the mid-viewport should stay on the same day-unit.
        val mid = viewport / 2
        val midScroll = GraphViewport.scrollAfterZoom(
            oldDw, newDw, oldScroll, mid, newDw * nDays, viewport,
        )
        val oldAnchor = (oldScroll + mid) / oldDw
        val newAnchor = (midScroll + mid) / newDw
        assertEquals(oldAnchor, newAnchor, 1e-9)
    }
}


class ReadingOrderTest {
    init { BPDate.zone = ZoneOffset.ofHours(7) }

    private data class Row(val id: Long, val measuredAt: String, val receivedAt: String = "")

    private fun order(rows: List<Row>) = ReadingOrder.newestFirst(rows, { it.measuredAt }, { it.receivedAt }, { it.id }).map { it.id }

    @Test fun newestMeasurementFirstRegardlessOfInsertOrder() {
        // Inserted/imported out of order: an old reading synced in last must not jump to the top.
        val rows = listOf(
            Row(1, "2026-11-20T08:00:00+07:00"),
            Row(2, "2026-11-20T21:00:00+07:00"),
            Row(3, "2026-11-19T07:45:00+07:00"),   // imported later, measured earlier
            Row(4, "2026-11-20T16:00:00+07:00"),
        )
        assertEquals(listOf(2L, 4L, 1L, 3L), order(rows))
    }

    @Test fun mixedOffsetsAndLegacyFormatSortByInstant() {
        val rows = listOf(
            Row(1, "2026-11-20T09:00:00+07:00"),          // 02:00Z
            Row(2, "2026-11-20T02:30:00Z"),               // 09:30 local, newer though the string sorts lower
            Row(3, "2026-11-20 08:30:00"),                // legacy local format
        )
        assertEquals(listOf(2L, 1L, 3L), order(rows))
    }

    @Test fun newReadingGoesToTopLine() {
        val before = listOf(Row(1, "2026-11-20T08:00:00+07:00"), Row(2, "2026-11-20T08:30:00+07:00"))
        assertEquals(2L, order(before).first())
        val after = before + Row(3, "2026-11-20T09:00:00+07:00")   // a new BLE measurement is saved
        assertEquals(listOf(3L, 2L, 1L), order(after))
    }

    @Test fun tiesUseReceivedThenIdAndUnparseableGoLast() {
        val rows = listOf(
            Row(1, "bad-date"),
            Row(2, "2026-11-20T08:00:00+07:00", "2026-11-20T08:00:05+07:00"),
            Row(3, "2026-11-20T08:00:00+07:00", "2026-11-20T08:01:00+07:00"),
            Row(4, "2026-11-20T08:00:00+07:00", "2026-11-20T08:01:00+07:00"),
        )
        assertEquals(listOf(4L, 3L, 2L, 1L), order(rows))
    }
}
