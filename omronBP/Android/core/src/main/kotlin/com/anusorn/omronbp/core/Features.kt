package com.anusorn.omronbp.core

import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Full date + time: stored ISO 8601 with offset; legacy 'yyyy-MM-dd HH:mm:ss' rows still readable. */
object BPDate {
    var zone: ZoneId = ZoneId.systemDefault()
    private val legacy = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")
    fun store(t: LocalDateTime): String = t.atZone(zone).toOffsetDateTime().format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)
    fun parse(s: String?): OffsetDateTime? {
        if (s.isNullOrBlank()) return null
        return runCatching { OffsetDateTime.parse(s) }.getOrNull()
            ?: runCatching { LocalDateTime.parse(s, legacy).atZone(zone).toOffsetDateTime() }.getOrNull()
    }
    private fun f(p: String, t: OffsetDateTime) = t.atZoneSameInstant(zone).format(DateTimeFormatter.ofPattern(p))
    fun display(t: OffsetDateTime) = f("dd/MM/yyyy HH:mm", t)
    fun chartLabel(t: OffsetDateTime) = f("dd/MM/yy", t) + "\n" + f("HH:mm", t)
    fun timeOnly(t: OffsetDateTime) = f("HH:mm", t)
    fun dayLabel(t: OffsetDateTime) = f("dd/MM/yyyy", t)
    fun dayKey(t: OffsetDateTime) = f("yyyy-MM-dd", t)
    fun sheets(t: OffsetDateTime) = f("dd/MM/yyyy HH:mm:ss", t)
}

/** Day grouping: readings of a day are contiguous, days separated by DAY_GAP. */
object DayLayout {
    const val CLUSTER = 1.0
    const val DAY_GAP = 1.0
    data class Result(val centers: List<Double>, val blocks: List<ClosedFloatingPointRange<Double>>)
    fun compute(days: List<Int>): Result {
        val c = mutableListOf<Double>(); val b = mutableListOf<ClosedFloatingPointRange<Double>>()
        var x = 0.0
        days.forEachIndexed { k, n ->
            if (k > 0) x += DAY_GAP
            val start = x
            repeat(n) { c += x + CLUSTER / 2; x += CLUSTER }
            b += start..x
        }
        return Result(c, b)
    }
}

/** Report viewer zoom: 25%–400%, ×1.25 steps, fit-width, reset. */
class ZoomState(zoom: Double = 1.0) {
    var zoom = clamp(zoom); private set
    fun zoomIn() = apply { zoom = clamp(r6(zoom * STEP)) }
    fun zoomOut() = apply { zoom = clamp(r6(zoom / STEP)) }
    fun reset() = apply { zoom = 1.0 }
    fun fitWidth(content: Double, viewport: Double, margin: Double = 0.0) = apply { if (content > 0) zoom = clamp((viewport - 2 * margin) / content) }
    val percent get() = (zoom * 100).roundToInt()
    companion object {
        const val MIN = 0.25; const val MAX = 4.0; const val STEP = 1.25
        fun clamp(z: Double) = max(MIN, min(MAX, z))
        private fun r6(z: Double) = Math.round(z * 1e6) / 1e6
    }
}

/** Fixed Google Sheet for all platforms. */
object SheetsMapping {
    const val SHEET_NAME = "Omron HEM-7600T BP Readings"
    const val TAB = "readings"
    val HEADER = listOf("วันที่และเวลาที่วัด", "received_at", "systolic", "diastolic", "map", "pulse", "unit", "user_id", "status", "status_text")
    data class DriveFile(val id: String, val createdTime: String)
    fun pickOldest(files: List<DriveFile>): String? = files.sortedWith(compareBy({ it.createdTime }, { it.id })).firstOrNull()?.id
    fun driveQuery() = "name = '$SHEET_NAME' and mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false"
    fun row(measuredAt: OffsetDateTime?, receivedAt: OffsetDateTime, r: BPReading): List<String> {
        fun n(v: Double?) = v?.let { val x = Math.round(it * 10) / 10.0; if (x % 1.0 == 0.0) x.toLong().toString() else x.toString() } ?: ""
        return listOf(BPDate.sheets(measuredAt ?: receivedAt), BPDate.sheets(receivedAt), n(r.systolicMmHg), n(r.diastolicMmHg),
            n(r.mapMmHg), n(r.pulse), "mmHg", r.userId?.toString() ?: "", r.status?.toString() ?: "", r.warnings.joinToString(", "))
    }
}

/**
 * Display order for reading lists: the most recent measurement always comes first, by the parsed
 * measurement instant (not by string or insert/import/sync order, so mixed offsets and the legacy
 * "yyyy-MM-dd HH:mm:ss" format sort correctly). Ties fall back to [received] (newest first), then [id]
 * (highest first). Rows whose date cannot be parsed go to the end.
 */
object ReadingOrder {
    fun <T> newestFirst(
        items: List<T>,
        measuredAt: (T) -> String?,
        received: (T) -> String? = { null },
        id: (T) -> Long = { 0L },
    ): List<T> {
        val keyed = items.map { Triple(it, BPDate.parse(measuredAt(it))?.toInstant(), BPDate.parse(received(it))?.toInstant()) }
        return keyed.sortedWith(
            compareBy<Triple<T, java.time.Instant?, java.time.Instant?>> { it.second == null }
                .thenByDescending { it.second }
                .thenByDescending { it.third }
                .thenByDescending { id(it.first) }
        ).map { it.first }
    }
}
