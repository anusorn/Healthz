package com.anusorn.omronbp.core

import java.time.LocalDateTime
import kotlin.math.pow

/** One Blood Pressure Measurement (0x2A35). */
data class BPReading(
    val unit: Unit,
    val systolic: Double?,
    val diastolic: Double?,
    val map: Double?,
    val timestamp: LocalDateTime? = null,
    val pulse: Double? = null,
    val userId: Int? = null,
    val status: Int? = null,
) {
    enum class Unit { MMHG, KPA }

    private fun mmHg(v: Double?) = v?.let { if (unit == Unit.KPA) it * KPA_TO_MMHG else it }
    val systolicMmHg get() = mmHg(systolic)
    val diastolicMmHg get() = mmHg(diastolic)
    val mapMmHg get() = mmHg(map)
    val level get() = BPLevel.of(systolicMmHg, diastolicMmHg)

    val warnings: List<String>
        get() = WARN.filter { (bit, _) -> (status ?: 0) and bit != 0 }.map { it.second }

    companion object {
        const val KPA_TO_MMHG = 7.50062
        val WARN = listOf(0x01 to "ขยับตัว", 0x02 to "ผ้าพันแขนหลวม", 0x04 to "ชีพจรผิดจังหวะ", 0x20 to "ตำแหน่งวัดไม่ถูก")
    }
}

object BPParser {
    private val NAN_CODES = setOf(0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801)

    /** IEEE-11073 SFLOAT; null for NaN/NRes/±INF/reserved. */
    fun sfloat(raw: Int): Double? {
        var m = raw and 0x0FFF
        var e = (raw shr 12) and 0xF
        if (m in NAN_CODES) return null
        if (m >= 0x0800) m -= 0x1000
        if (e >= 0x8) e -= 0x10
        return m * 10.0.pow(e)
    }

    fun parse(b: ByteArray): BPReading? {
        if (b.size < 7) return null
        fun u8(i: Int) = b[i].toInt() and 0xFF
        fun u16(i: Int): Int? = if (i + 1 < b.size) u8(i) or (u8(i + 1) shl 8) else null
        val f = u8(0)
        var i = 7
        var ts: LocalDateTime? = null
        var pulse: Double? = null
        var uid: Int? = null
        var st: Int? = null
        if (f and 0x02 != 0) {
            if (i + 7 > b.size) return null
            ts = runCatching { LocalDateTime.of(u16(i)!!, u8(i + 2), u8(i + 3), u8(i + 4), u8(i + 5), u8(i + 6)) }.getOrNull()
            i += 7
        }
        if (f and 0x04 != 0) { pulse = sfloat(u16(i) ?: return null); i += 2 }
        if (f and 0x08 != 0) { if (i >= b.size) return null; uid = u8(i); i += 1 }
        if (f and 0x10 != 0) { st = u16(i) ?: return null; i += 2 }
        return BPReading(
            unit = if (f and 0x01 != 0) BPReading.Unit.KPA else BPReading.Unit.MMHG,
            systolic = sfloat(u16(1)!!), diastolic = sfloat(u16(3)!!), map = sfloat(u16(5)!!),
            timestamp = ts, pulse = pulse, userId = uid, status = st,
        )
    }

    /** Encode an mmHg reading (exponent 0). Used by tests and the Android peripheral emulator. */
    fun encode(sys: Int, dia: Int, map: Int, time: LocalDateTime?, pulse: Int?, userId: Int?, status: Int?): ByteArray {
        val out = ArrayList<Byte>()
        var f = 0
        fun put16(v: Int) { out += (v and 0xFF).toByte(); out += ((v shr 8) and 0xFF).toByte() }
        fun sf(v: Int) = v and 0x0FFF
        put16(sf(sys)); put16(sf(dia)); put16(sf(map))
        time?.let { f = f or 0x02; put16(it.year); listOf(it.monthValue, it.dayOfMonth, it.hour, it.minute, it.second).forEach { v -> out += v.toByte() } }
        pulse?.let { f = f or 0x04; put16(sf(it)) }
        userId?.let { f = f or 0x08; out += it.toByte() }
        status?.let { f = f or 0x10; put16(it) }
        return byteArrayOf(f.toByte()) + out.toByteArray()
    }
}
