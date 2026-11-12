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
        // 21:46 is 22*3600 - 14*60 = 78240 / 86400
        val expectedFirst = (21 * 3600 + 46 * 60) / 86400.0
        val expectedSecond = 2.0 + (6 * 3600 + 5 * 60) / 86400.0
        assertEquals(expectedFirst, m.points[0].x, 1e-9)
        assertEquals(expectedSecond, m.points[1].x, 1e-9)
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
        assertEquals(0.5, m.points[1].x, 1e-9)
    }

    @Test fun twoHourInteriorTicks() {
        assertEquals(11, HistoryGraphData.interiorHourTicks.size)
        assertEquals(listOf(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22), HistoryGraphData.interiorHourTicks)
        assertEquals(12, HistoryGraphData.SLOTS_PER_DAY)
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
        assertEquals(3.0 / 24.0, GraphViewport.MIN_SPAN_DAYS, 1e-12)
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
