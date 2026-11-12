package com.anusorn.omronbp.core

import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.temporal.ChronoUnit
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max

/**
 * One reading on the history graph.
 * [x] is in day units: 0 is midnight of the first day, 1 is midnight of the next day, and so on,
 * with the reading placed at its real local time within that day.
 */
data class GraphPoint(
    val measuredAt: OffsetDateTime,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
    val timeLabel: String,
    val x: Double,
)

/** One calendar day on the X axis: equal width, date drawn at the left boundary. */
data class GraphDay(
    val date: LocalDate,
    val dateLabel: String,
    val xStart: Double,
)

/** One stored reading as the graph mapper needs it (no Room dependency). */
data class GraphReading(
    val measuredAt: String,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
)

/**
 * Y-range and a time-linear X axis ready for the Compose canvas.
 * Empty calendar days between the first and last reading are kept so every day has the same width.
 */
data class HistoryGraphModel(
    val points: List<GraphPoint>,
    val days: List<GraphDay>,
    val yMin: Double,
    val yMax: Double,
) {
    val isEmpty: Boolean get() = points.isEmpty()
    /** Right edge of the last day, in day units (equal to [days].size). */
    val xMax: Double get() = days.size.toDouble()
}

/**
 * Maps stored readings onto a chronological systolic / diastolic / pulse series
 * with a calendar-time X axis. Unparseable dates and rows with no values are dropped.
 * The Y axis is padded and always includes the 80 and 120 mmHg reference lines when there is data.
 */
object HistoryGraphData {
    const val REF_DIA = 80.0
    const val REF_SYS = 120.0
    const val SLOTS_PER_DAY = 12
    const val HOURS_PER_SLOT = 2
    private const val SECONDS_PER_DAY = 24 * 60 * 60

    /**
     * Hour-of-day of the 11 interior two-hour gridlines (2, 4, …, 22).
     * Day boundaries themselves are drawn as bold dividers, not as these faint lines.
     */
    val interiorHourTicks: List<Int> = (1 until SLOTS_PER_DAY).map { it * HOURS_PER_SLOT }

    /** Builds a graph model from stored readings in any order. */
    fun build(readings: List<GraphReading>): HistoryGraphModel {
        val parsed = readings.mapNotNull { r ->
            val t = BPDate.parse(r.measuredAt) ?: return@mapNotNull null
            if (r.systolic == null && r.diastolic == null && r.pulse == null) return@mapNotNull null
            Triple(t, r, t.atZoneSameInstant(BPDate.zone).toLocalDateTime())
        }.sortedBy { it.first }
        if (parsed.isEmpty()) return HistoryGraphModel(emptyList(), emptyList(), 0.0, 200.0)

        val firstDay = parsed.first().third.toLocalDate()
        val lastDay = parsed.last().third.toLocalDate()
        val days = generateSequence(firstDay) { it.plusDays(1) }
            .takeWhile { !it.isAfter(lastDay) }
            .mapIndexed { i, d -> GraphDay(d, d.format(java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy")), i.toDouble()) }
            .toList()

        val points = parsed.map { (t, r, local) ->
            val dayIndex = ChronoUnit.DAYS.between(firstDay, local.toLocalDate()).toDouble()
            val frac = local.toLocalTime().toSecondOfDay().toDouble() / SECONDS_PER_DAY
            GraphPoint(t, r.systolic, r.diastolic, r.pulse, BPDate.timeOnly(t), dayIndex + frac)
        }

        val values = points.flatMap { listOfNotNull(it.systolic, it.diastolic, it.pulse) }
        val rawMin = values.min()
        val rawMax = values.max()
        val paddedMin = minOf(rawMin, REF_DIA) - 10.0
        val paddedMax = maxOf(rawMax, REF_SYS) + 10.0
        val yMin = max(0.0, floor(paddedMin / 10.0) * 10.0)
        val yMax = ceil(paddedMax / 10.0) * 10.0
        return HistoryGraphModel(points, days, yMin, yMax)
    }

    /**
     * Picks which time labels to draw so they do not overlap at the current zoom.
     * [xs] are pixel X positions in left-to-right (chronological) order.
     * [minSpacing] is the minimum gap in pixels between two shown labels.
     * Walking left to right, a label is shown when it is far enough from the last one that was kept.
     */
    fun pickTimeLabels(xs: List<Float>, minSpacing: Float): List<Boolean> {
        if (xs.isEmpty()) return emptyList()
        val shown = MutableList(xs.size) { false }
        var last = -Float.MAX_VALUE / 4
        for (i in xs.indices) {
            if (xs[i] - last >= minSpacing) {
                shown[i] = true
                last = xs[i]
            }
        }
        return shown
    }
}


/**
 * Visible time-span of the history graph, in day units.
 * The default view shows 2 calendar days; the user can pinch in to about 3 hours
 * or out to 7 days (one week).
 */
object GraphViewport {
    const val DEFAULT_SPAN_DAYS = 2.0
    /** Tightest zoom: 3 hours, so one day can be inspected closely. */
    const val MIN_SPAN_DAYS = 3.0 / 24.0
    /** Widest zoom: one week on screen. */
    const val MAX_SPAN_DAYS = 7.0
    const val PRESET_DAY = 1.0
    const val PRESET_TWO_DAYS = 2.0
    const val PRESET_WEEK = 7.0

    /** Clamps a visible span to [[MIN_SPAN_DAYS], [MAX_SPAN_DAYS]]. */
    fun clampSpan(spanDays: Double): Double = spanDays.coerceIn(MIN_SPAN_DAYS, MAX_SPAN_DAYS)

    /**
     * Applies a pinch-zoom factor ([zoomFactor] > 1 zooms in, narrowing the span)
     * and clamps the result.
     */
    fun applyZoom(currentSpanDays: Double, zoomFactor: Double): Double {
        if (zoomFactor <= 0.0 || zoomFactor.isNaN()) return clampSpan(currentSpanDays)
        return clampSpan(currentSpanDays / zoomFactor)
    }

    /** Pixel width of one calendar day for a viewport showing [spanDays]. */
    fun dayWidthPx(viewportPx: Double, spanDays: Double): Double {
        val span = spanDays.coerceAtLeast(1e-9)
        return viewportPx / span
    }

    /**
     * Scroll offset that places the right edge of the content at the right edge of the viewport.
     * Zero when the content is narrower than the viewport (the layout should right-align it).
     */
    fun scrollToEnd(contentWidthPx: Double, viewportPx: Double): Double =
        (contentWidthPx - viewportPx).coerceAtLeast(0.0)

    /**
     * Scroll offset after a zoom, keeping the content under [focusViewportPx] stationary.
     * [oldScroll] and [focusViewportPx] are in pixels of the pre-zoom layout.
     */
    fun scrollAfterZoom(
        oldDayWidthPx: Double,
        newDayWidthPx: Double,
        oldScrollPx: Double,
        focusViewportPx: Double,
        newContentWidthPx: Double,
        viewportPx: Double,
    ): Double {
        val safeOld = oldDayWidthPx.coerceAtLeast(1e-9)
        val anchorDays = (oldScrollPx + focusViewportPx) / safeOld
        val newScroll = anchorDays * newDayWidthPx - focusViewportPx
        val maxScroll = (newContentWidthPx - viewportPx).coerceAtLeast(0.0)
        return newScroll.coerceIn(0.0, maxScroll)
    }
}
