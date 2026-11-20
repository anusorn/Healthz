package com.anusorn.omronbp.core

import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.temporal.ChronoUnit
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max

/**
 * One reading on the history graph.
 * Inside a day the reading is placed by its order of measurement ([slot], 0-based, of [dayCount]), not by clock time.
 * [x] is in day units (0 = left edge of the first day): `dayIndex + slot / dayCount`, i.e. the position without the
 * on-screen left padding; the canvas uses [HistoryGraphData.pointPx] to add the padding in pixels.
 * [timeLabel] (HH:mm) is drawn as text above the systolic point instead of on the axis.
 */
data class GraphPoint(
    val measuredAt: OffsetDateTime,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
    val timeLabel: String,
    val x: Double,
    val slot: Int = 0,
    val dayIndex: Int = 0,
    val dayCount: Int = 1,
) {
    /** Highest of the three values (top of the grey connector). */
    val topValue: Double? get() = listOfNotNull(systolic, diastolic, pulse).maxOrNull()
    /** Lowest of the three values (bottom of the grey connector). */
    val bottomValue: Double? get() = listOfNotNull(systolic, diastolic, pulse).minOrNull()
    /** Value the HH:mm label sits above: systolic, or the highest value if systolic is missing. */
    val labelValue: Double? get() = systolic ?: topValue
}

/**
 * One calendar day on the X axis: equal width, date drawn at the left boundary.
 * [count] is the number of readings that day (0 for an empty day kept as a spacer).
 */
data class GraphDay(
    val date: LocalDate,
    val dateLabel: String,
    val xStart: Double,
    val count: Int = 0,
)

/** One stored reading as the graph mapper needs it (no Room dependency). */
data class GraphReading(
    val measuredAt: String,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
)

/**
 * Y-range and a reading-index X axis ready for the Compose canvas.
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
 * Maps stored readings onto a chronological systolic / diastolic / pulse series.
 * X axis: one equal-width block per calendar day. Inside a day the readings are spread evenly by their order
 * (1st, 2nd, ... reading of the day), whatever the clock time: with n readings, step = (dayWidth - pad) / n and
 * reading i sits at dayLeft + pad + i * step, so one empty step remains after the last reading ([pointPx]).
 * Unparseable dates and rows with no values are dropped.
 * The Y axis is padded and always includes the 80 and 120 mmHg reference lines when there is data.
 */
object HistoryGraphData {
    const val REF_DIA = 80.0
    const val REF_SYS = 120.0
    /** Left padding inside each day, in dp, so the first time label is not cut by the day divider. */
    const val DAY_PAD_DP = 16f

    /**
     * Pixel X of reading [index] (0-based) out of [count] readings in a day that starts at [dayLeftPx]
     * and is [dayWidthPx] wide: dayLeft + pad + index * (dayWidth - pad) / count.
     * The padding is limited to a quarter of the day so very narrow (zoomed-out) days still work.
     */
    fun pointPx(dayLeftPx: Float, dayWidthPx: Float, index: Int, count: Int, padPx: Float): Float {
        val n = count.coerceAtLeast(1)
        val pad = padPx.coerceIn(0f, dayWidthPx / 4f)
        val step = (dayWidthPx - pad) / n
        return dayLeftPx + pad + index * step
    }

    /** Pixel distance between neighbouring readings of a day with [count] readings (see [pointPx]). */
    fun stepPx(dayWidthPx: Float, count: Int, padPx: Float): Float =
        (dayWidthPx - padPx.coerceIn(0f, dayWidthPx / 4f)) / count.coerceAtLeast(1)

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
        val counts = parsed.groupingBy { it.third.toLocalDate() }.eachCount()
        val fmt = java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy")
        val days = generateSequence(firstDay) { it.plusDays(1) }
            .takeWhile { !it.isAfter(lastDay) }
            .mapIndexed { i, d ->
                GraphDay(d, d.format(fmt), i.toDouble(), counts[d] ?: 0)
            }
            .toList()

        val seen = HashMap<LocalDate, Int>()
        val points = parsed.map { (t, r, local) ->
            val date = local.toLocalDate()
            val dayIndex = ChronoUnit.DAYS.between(firstDay, date).toInt()
            val idx = seen.getOrDefault(date, 0)
            seen[date] = idx + 1
            val n = days[dayIndex].count
            GraphPoint(t, r.systolic, r.diastolic, r.pulse, BPDate.timeOnly(t), dayIndex + idx.toDouble() / n, idx, dayIndex, n)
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

    /**
     * True when an HH:mm label [labelWidthPx] wide fits horizontally in the gap [stepPx] between two readings
     * (with a small [paddingPx]); otherwise the UI draws the labels rotated (vertical) above the points.
     */
    fun labelsFitHorizontally(stepPx: Float, labelWidthPx: Float, paddingPx: Float = 4f): Boolean =
        stepPx >= labelWidthPx + paddingPx
}

/**
 * Visible time-span of the history graph, in day units.
 * The default view shows 2 calendar days; the user can pinch in to half a day (5 reading slots)
 * or out to 7 days (one week).
 */
object GraphViewport {
    const val DEFAULT_SPAN_DAYS = 2.0
    /** Tightest zoom: half a day (5 of the 10 reading slots), so one day can be inspected closely. */
    const val MIN_SPAN_DAYS = 0.5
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
