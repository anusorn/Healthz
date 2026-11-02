package com.anusorn.omronbp.core

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import java.time.LocalDateTime
import java.time.ZoneOffset

class BPParserTest {
    private fun sf(m: Int, e: Int = 0) = ((e and 0xF) shl 12) or (m and 0x0FFF)
    private fun pkt(f: Int, s: Int, d: Int, m: Int, vararg rest: Int) =
        (intArrayOf(f, s and 0xFF, s shr 8, d and 0xFF, d shr 8, m and 0xFF, m shr 8) + rest).map { it.toByte() }.toByteArray()

    @ParameterizedTest @ValueSource(ints = [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801])
    fun sfloatNaN(code: Int) = assertNull(BPParser.sfloat(code))

    @Test fun sfloatValues() {
        assertEquals(120.0, BPParser.sfloat(sf(120)))
        assertEquals(-1.0, BPParser.sfloat(0x0FFF))
        assertEquals(16.0, BPParser.sfloat(sf(160, -1))!!, 1e-9)
        assertEquals(120.0, BPParser.sfloat(sf(12, 1)))
    }

    @Test fun fullPacket() {
        val r = BPParser.parse(pkt(0x1E, sf(120), sf(80), sf(93), 0xEA, 0x07, 11, 1, 21, 5, 30, 72, 0, 1, 0x04, 0))!!
        assertEquals(BPReading.Unit.MMHG, r.unit)
        assertEquals(listOf(120.0, 80.0, 93.0, 72.0), listOf(r.systolic, r.diastolic, r.map, r.pulse))
        assertEquals(LocalDateTime.of(2026, 11, 1, 21, 5, 30), r.timestamp)
        assertEquals(1, r.userId); assertEquals(listOf("ชีพจรผิดจังหวะ"), r.warnings)
    }

    @Test fun kpa() {
        val r = BPParser.parse(pkt(0x01, 0xF000 or 160, 0xF000 or 107, 0x07FF))!!
        assertEquals(BPReading.Unit.KPA, r.unit)
        assertEquals(120.0, r.systolicMmHg!!, 0.1); assertNull(r.map); assertNull(r.pulse)
    }

    @Test fun allFlagCombos() {
        for (f in 0 until 32) {
            val b = BPParser.encode(120, 80, 93, if (f and 2 != 0) LocalDateTime.of(2026, 11, 1, 8, 0) else null,
                if (f and 4 != 0) 72 else null, if (f and 8 != 0) 2 else null, if (f and 16 != 0) 5 else null)
            if (f and 1 != 0) b[0] = (b[0].toInt() or 1).toByte()
            val r = BPParser.parse(b)!!
            assertEquals(f and 1 != 0, r.unit == BPReading.Unit.KPA)
            assertEquals(f and 2 != 0, r.timestamp != null)
            assertEquals(if (f and 4 != 0) 72.0 else null, r.pulse)
            assertEquals(if (f and 8 != 0) 2 else null, r.userId)
            assertEquals(if (f and 16 != 0) 5 else null, r.status)
        }
    }

    @Test fun invalidDateAndTruncated() {
        assertNull(BPParser.parse(pkt(0x02, 1, 1, 1, 0xEA, 0x07, 2, 31, 0, 0, 0))!!.timestamp)
        assertNull(BPParser.parse(byteArrayOf(0, 1, 2)))
        assertNull(BPParser.parse(pkt(0x04, 1, 1, 1)))
    }

    @Test fun emulatorPacketIs0x1E() {
        val b = BPParser.encode(118, 76, 90, LocalDateTime.of(2026, 11, 2, 22, 0), 68, 1, 0)
        assertEquals(0x1E, b[0].toInt()); assertEquals(19, b.size)
        assertEquals(BPLevel.NORMAL, BPParser.parse(b)!!.level)
    }
}

class BPLevelTest {
    @Test fun thresholds() {
        val cases = listOf(Triple(85.0, 70.0, BPLevel.LOW), Triple(110.0, 55.0, BPLevel.LOW), Triple(110.0, 70.0, BPLevel.NORMAL),
            Triple(119.0, 79.0, BPLevel.NORMAL), Triple(120.0, 70.0, BPLevel.ELEVATED), Triple(110.0, 80.0, BPLevel.ELEVATED),
            Triple(139.0, 89.0, BPLevel.ELEVATED), Triple(140.0, 70.0, BPLevel.HIGH), Triple(110.0, 90.0, BPLevel.HIGH))
        cases.forEach { (s, d, lv) -> assertEquals(lv, BPLevel.of(s, d), "$s/$d") }
        assertEquals(BPLevel.NORMAL, BPLevel.of(null, null))
        assertEquals(listOf("#3498db", "#2ecc71", "#f39c12", "#e74c3c"), BPLevel.values().map { it.hex })
    }
}

class FeaturesTest {
    init { BPDate.zone = ZoneOffset.ofHours(7) }

    @Test fun dates() {
        val t = BPDate.parse("2026-11-02 22:51:00")!!
        assertEquals("2026-11-02T22:51:00+07:00", BPDate.store(LocalDateTime.of(2026, 11, 2, 22, 51)))
        assertEquals(t, BPDate.parse("2026-11-02T22:51:00+07:00"))
        assertEquals("02/11/2026 22:51", BPDate.display(t))
        assertEquals("02/11/26\n22:51", BPDate.chartLabel(t))
        assertNull(BPDate.parse("x"))
    }

    @Test fun dayGap() {
        for (days in listOf(listOf(1), listOf(2, 1, 3), listOf(4, 4))) {
            val r = DayLayout.compute(days)
            r.blocks.zipWithNext().forEach { (a, b) -> assertEquals(DayLayout.DAY_GAP, b.start - a.endInclusive, 1e-9) }
            var i = 0
            for (n in days) { r.centers.subList(i, i + n).zipWithNext().forEach { (p, q) -> assertEquals(DayLayout.CLUSTER, q - p, 1e-9) }; i += n }
        }
    }

    @Test fun zoom() {
        val z = ZoomState()
        assertEquals(1.25, z.zoomIn().zoom); assertEquals(1.0, z.zoomOut().zoom)
        repeat(30) { z.zoomIn() }; assertEquals(4.0, z.zoom)
        repeat(60) { z.zoomOut() }; assertEquals(0.25, z.zoom); assertEquals(25, z.percent)
        assertEquals(980.0 / 1169.0, z.fitWidth(1169.0, 1000.0, 10.0).zoom, 1e-9)
    }

    @Test fun sheets() {
        assertEquals("a", SheetsMapping.pickOldest(listOf(SheetsMapping.DriveFile("b", "2026-02-01T00:00:00Z"), SheetsMapping.DriveFile("a", "2025-01-01T00:00:00Z"))))
        assertNull(SheetsMapping.pickOldest(emptyList()))
        val r = BPReading(BPReading.Unit.MMHG, 120.0, 80.0, 93.0, pulse = 72.0, userId = 1, status = 5)
        val row = SheetsMapping.row(BPDate.parse("2026-11-02 22:51:00"), BPDate.parse("2026-11-02 22:51:05")!!, r)
        assertEquals(listOf("02/11/2026 22:51:00", "02/11/2026 22:51:05", "120", "80", "93", "72", "mmHg", "1", "5", "ขยับตัว, ชีพจรผิดจังหวะ"), row)
        assertEquals(SheetsMapping.HEADER.size, row.size)
    }
}
