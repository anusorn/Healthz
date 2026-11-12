package com.anusorn.omronbp.core

import java.time.OffsetDateTime
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max

/** One point on the history graph, already sorted oldest-to-newest by [HistoryGraphData.build]. */
data class GraphPoint(
    val measuredAt: OffsetDateTime,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
    val xLabel: String,
)

/** One stored reading as the graph mapper needs it (no Room dependency). */
data class GraphReading(
    val measuredAt: String,
    val systolic: Double?,
    val diastolic: Double?,
    val pulse: Double?,
)

/** Y-range and chronological points ready for the Compose canvas. */
data class HistoryGraphModel(
    val points: List<GraphPoint>,
    val yMin: Double,
    val yMax: Double,
) {
    val isEmpty: Boolean get() = points.isEmpty()
}

/**
 * Maps stored readings onto a chronological systolic / diastolic / pulse series.
 * Unparseable dates and rows with no values are dropped. The Y axis is padded and
 * always includes the 80 and 120 mmHg reference lines when there is data.
 */
object HistoryGraphData {
    const val REF_DIA = 80.0
    const val REF_SYS = 120.0

    /** Builds a graph model from stored readings in any order. */
    fun build(readings: List<GraphReading>): HistoryGraphModel {
        val points = readings.mapNotNull { r ->
            val t = BPDate.parse(r.measuredAt) ?: return@mapNotNull null
            if (r.systolic == null && r.diastolic == null && r.pulse == null) return@mapNotNull null
            GraphPoint(t, r.systolic, r.diastolic, r.pulse, BPDate.chartLabel(t))
        }.sortedBy { it.measuredAt }
        if (points.isEmpty()) return HistoryGraphModel(emptyList(), 0.0, 200.0)
        val values = points.flatMap { listOfNotNull(it.systolic, it.diastolic, it.pulse) }
        val rawMin = values.min()
        val rawMax = values.max()
        val paddedMin = minOf(rawMin, REF_DIA) - 10.0
        val paddedMax = maxOf(rawMax, REF_SYS) + 10.0
        val yMin = max(0.0, floor(paddedMin / 10.0) * 10.0)
        val yMax = ceil(paddedMax / 10.0) * 10.0
        return HistoryGraphModel(points, yMin, yMax)
    }
}
