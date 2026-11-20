/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ui

import android.content.Context
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.anusorn.omronbp.R
import com.anusorn.omronbp.core.GraphPoint
import com.anusorn.omronbp.core.GraphViewport
import com.anusorn.omronbp.core.HistoryGraphData
import com.anusorn.omronbp.core.HistoryGraphModel
import kotlin.math.abs
import kotlin.math.roundToInt

private val SysColor = Color(0xFFE74C3C)
private val DiaColor = Color(0xFF3498DB)
private val PulseColor = Color(0xFF95A5A6)
private val ConnectorColor = Color(0x8C9E9E9E)
private val DividerColor = Color(0xFF333333)
private val AxisText = Color(0xFF555555)
/** Room above the plot for the date and the per-point time labels; little is needed below now the axis has no time ticks. */
private val GraphTop = 52.dp
private val GraphBottom = 12.dp

private const val UI_PREFS = "omronbp_ui"
private const val KEY_GRAPH_VISIBLE = "graph_visible"

/**
 * History graph of systolic, diastolic and pulse with scroll and pinch-zoom.
 * X axis: equal-width days; inside a day readings are spread evenly by order of measurement (not clock time)
 * and each reading carries its HH:mm as a text label above the SYS point. No grid background. The icon button next to the title hides or shows
 * the graph, and the choice is remembered in SharedPreferences.
 */
@Composable
fun HistoryGraph(model: HistoryGraphModel, modifier: Modifier = Modifier) {
    var spanDays by remember { mutableDoubleStateOf(GraphViewport.DEFAULT_SPAN_DAYS) }
    var snapToEnd by remember { mutableStateOf(true) }
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(UI_PREFS, Context.MODE_PRIVATE) }
    var visible by remember { mutableStateOf(prefs.getBoolean(KEY_GRAPH_VISIBLE, true)) }
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("กราฟความดันและชีพจร", style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            GraphToggleButton(visible) {
                visible = !visible
                prefs.edit().putBoolean(KEY_GRAPH_VISIBLE, visible).apply()
                if (visible) snapToEnd = true
            }
        }
        if (!visible) {
            // Graph hidden: only the title row with the show button remains.
        } else if (model.isEmpty) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(160.dp)
                    .padding(vertical = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "ยังไม่มีข้อมูลสำหรับกราฟ ความดันและชีพจรจะปรากฏที่นี่เมื่อมีค่าที่บันทึกไว้",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        } else {
            GraphLegend()
            ZoomPresetRow(spanDays) { next ->
                spanDays = GraphViewport.clampSpan(next)
                snapToEnd = true
            }
            GraphCanvas(
                model = model,
                spanDays = spanDays,
                snapToEnd = snapToEnd,
                onSnapConsumed = { snapToEnd = false },
                onSpanChange = { spanDays = it },
            )
        }
    }
}

/** Icon button (app-icon artwork) that hides or shows the graph; dimmed while the graph is hidden. */
@Composable
private fun GraphToggleButton(visible: Boolean, onToggle: () -> Unit) {
    val label = if (visible) "ซ่อนกราฟ" else "แสดงกราฟ"
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        IconButton(onClick = onToggle, modifier = Modifier.size(44.dp).semantics { contentDescription = label }) {
            Image(
                painterResource(R.drawable.ic_graph_toggle),
                contentDescription = null,
                modifier = Modifier.size(36.dp).alpha(if (visible) 1f else 0.55f),
            )
        }
        Text(label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Colour key for the three series; short labels that wrap instead of being truncated. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun GraphLegend() {
    FlowRow(
        Modifier.padding(top = 4.dp, bottom = 4.dp).fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        LegendSwatch(SysColor, "ตัวบน SYS")
        LegendSwatch(DiaColor, "ตัวล่าง DIA")
        LegendSwatch(PulseColor, "ชีพจร PULSE")
    }
}

/** One colour swatch and label. */
@Composable
private fun LegendSwatch(color: Color, label: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.size(10.dp).background(color, CircleShape))
        Text(label, style = MaterialTheme.typography.labelSmall, maxLines = 1)
    }
}

/** Preset visible spans: one day, two days (the default), or one week. */
@Composable
private fun ZoomPresetRow(spanDays: Double, onSpan: (Double) -> Unit) {
    val presets = listOf(
        "วัน" to GraphViewport.PRESET_DAY,
        "2 วัน" to GraphViewport.PRESET_TWO_DAYS,
        "สัปดาห์" to GraphViewport.PRESET_WEEK,
    )
    Row(
        Modifier.padding(bottom = 4.dp).fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        presets.forEach { (label, span) ->
            val selected = abs(spanDays - span) < 0.02
            FilterChip(selected = selected, onClick = { onSpan(span) }, label = { Text(label) })
        }
    }
}

/**
 * Scrollable, pinch-zoomable canvas: equal-width days, readings spread evenly by order, an HH:mm label on every reading.
 * The initial viewport shows exactly 2 calendar days, with the latest day at the right edge.
 * Pinch-zoom is clamped between half a day and 7 days; 1-finger drag still scrolls.
 */
@Composable
private fun GraphCanvas(
    model: HistoryGraphModel,
    spanDays: Double,
    snapToEnd: Boolean,
    onSnapConsumed: () -> Unit,
    onSpanChange: (Double) -> Unit,
) {
    val scroll = rememberScrollState()
    var viewportPx by remember { mutableIntStateOf(0) }
    var pendingScroll by remember { mutableStateOf<Int?>(null) }
    val currentSpan = rememberUpdatedState(spanDays)
    val currentOnSpanChange = rememberUpdatedState(onSpanChange)
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val yLabelStyle = TextStyle(fontSize = 9.sp, color = AxisText)
    val dateStyle = TextStyle(fontSize = 11.sp, color = DividerColor, fontWeight = FontWeight.Bold)
    val timeStyle = TextStyle(fontSize = 9.sp, color = DividerColor, fontWeight = FontWeight.Medium)
    val yAxisWidth = 36.dp
    val nDays = model.days.size.coerceAtLeast(1)
    val dayWidthPx = if (viewportPx > 0) GraphViewport.dayWidthPx(viewportPx.toDouble(), spanDays) else 0.0
    val chartWidthDp = with(density) {
        if (dayWidthPx > 0) (dayWidthPx * nDays).toFloat().toDp() else 400.dp
    }

    LaunchedEffect(spanDays, viewportPx, chartWidthDp, pendingScroll, snapToEnd) {
        if (viewportPx <= 0) return@LaunchedEffect
        val contentPx = dayWidthPx * nDays
        val target = pendingScroll
            ?: if (snapToEnd) GraphViewport.scrollToEnd(contentPx, viewportPx.toDouble()).roundToInt() else null
        if (target != null) {
            scroll.scrollTo(target.coerceAtLeast(0))
            pendingScroll = null
            if (snapToEnd) onSnapConsumed()
        }
    }

    Row(Modifier.fillMaxWidth().height(260.dp)) {
        Canvas(Modifier.width(yAxisWidth).fillMaxHeight()) {
            val top = GraphTop.toPx()
            val bottom = size.height - GraphBottom.toPx()
            val span = (model.yMax - model.yMin).let { if (it <= 0) 1.0 else it }
            val steps = 4
            for (i in 0..steps) {
                val v = model.yMax - (span * i / steps)
                val y = top + ((bottom - top) * i / steps)
                val text = v.roundToInt().toString()
                val layout = measurer.measure(text, yLabelStyle)
                drawText(layout, topLeft = Offset((size.width - layout.size.width - 4f), y - layout.size.height / 2f))
            }
        }
        Box(
            Modifier
                .weight(1f)
                .fillMaxHeight()
                .onSizeChanged { viewportPx = it.width }
                .pointerInput(viewportPx, nDays) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false)
                        do {
                            val event = awaitPointerEvent()
                            val pressed = event.changes.filter { it.pressed }
                            if (pressed.size >= 2 && viewportPx > 0) {
                                val zoom = event.calculateZoom()
                                if (zoom != 1f && zoom.isFinite()) {
                                    val oldSpan = currentSpan.value
                                    val newSpan = GraphViewport.applyZoom(oldSpan, zoom.toDouble())
                                    if (newSpan != oldSpan) {
                                        val oldDw = GraphViewport.dayWidthPx(viewportPx.toDouble(), oldSpan)
                                        val newDw = GraphViewport.dayWidthPx(viewportPx.toDouble(), newSpan)
                                        val focus = event.calculateCentroid().x.toDouble()
                                        pendingScroll = GraphViewport.scrollAfterZoom(
                                            oldDw, newDw, scroll.value.toDouble(), focus,
                                            newDw * nDays, viewportPx.toDouble(),
                                        ).roundToInt()
                                        currentOnSpanChange.value(newSpan)
                                    }
                                    pressed.forEach { it.consume() }
                                }
                            }
                        } while (event.changes.any { it.pressed })
                    }
                }
                .horizontalScroll(scroll),
            contentAlignment = Alignment.CenterEnd,
        ) {
            Canvas(Modifier.width(chartWidthDp).fillMaxHeight()) {
                val left = 8.dp.toPx()
                val right = size.width - 8.dp.toPx()
                val top = GraphTop.toPx()
                val bottom = size.height - GraphBottom.toPx()
                val plotH = (bottom - top).coerceAtLeast(1f)
                val plotW = (right - left).coerceAtLeast(1f)
                val xMax = model.xMax.let { if (it <= 0) 1.0 else it }
                val ySpan = (model.yMax - model.yMin).let { if (it <= 0) 1.0 else it }
                fun yOf(v: Double): Float = top + ((model.yMax - v) / ySpan * plotH).toFloat()
                fun xOf(x: Double): Float = left + (x / xMax * plotW).toFloat()

                val dash = PathEffect.dashPathEffect(floatArrayOf(8f, 8f), 0f)
                // No grid background: only the dashed 80/120 reference lines and the day dividers.
                drawLine(DiaColor.copy(alpha = 0.5f), Offset(left, yOf(HistoryGraphData.REF_DIA)), Offset(right, yOf(HistoryGraphData.REF_DIA)), 1.5f, pathEffect = dash)
                drawLine(SysColor.copy(alpha = 0.5f), Offset(left, yOf(HistoryGraphData.REF_SYS)), Offset(right, yOf(HistoryGraphData.REF_SYS)), 1.5f, pathEffect = dash)
                for (i in 0..nDays) {
                    val x = xOf(i.toDouble())
                    drawLine(DividerColor, Offset(x, top - 4.dp.toPx()), Offset(x, bottom), 2.5f)
                }
                for (day in model.days) {
                    val layout = measurer.measure(day.dateLabel, dateStyle)
                    val x = xOf(day.xStart) + 4.dp.toPx()
                    drawText(layout, topLeft = Offset(x, 2.dp.toPx()))
                }

                // Readings spread evenly by order inside each day: step = (dayWidth - pad) / n,
                // reading i at dayLeft + pad + i * step (one empty step after the last reading).
                val dayW = (plotW / xMax).toFloat()
                val pad = HistoryGraphData.DAY_PAD_DP.dp.toPx()
                val xs = model.points.map { p -> HistoryGraphData.pointPx(xOf(p.dayIndex.toDouble()), dayW, p.slot, p.dayCount, pad) }

                // Thin grey vertical connector through SYS, DIA and PULSE of each reading.
                model.points.forEachIndexed { i, p ->
                    val hi = p.topValue ?: return@forEachIndexed
                    val lo = p.bottomValue ?: return@forEachIndexed
                    if (hi > lo) drawLine(ConnectorColor, Offset(xs[i], yOf(hi)), Offset(xs[i], yOf(lo)), 1.5.dp.toPx())
                }

                val lineW = 3.dp.toPx()
                val dotR = 4.5.dp.toPx()
                val ringW = 1.5.dp.toPx()
                fun series(color: Color, pick: (GraphPoint) -> Double?) {
                    val pts = model.points.indices.mapNotNull { i -> pick(model.points[i])?.let { Offset(xs[i], yOf(it)) } }
                    if (pts.isEmpty()) return
                    if (pts.size >= 2) {
                        val path = Path().apply {
                            moveTo(pts.first().x, pts.first().y)
                            pts.drop(1).forEach { lineTo(it.x, it.y) }
                        }
                        drawPath(path, color, style = Stroke(width = lineW, cap = StrokeCap.Round, join = StrokeJoin.Round))
                    }
                    pts.forEach {
                        drawCircle(Color.White, radius = dotR + ringW, center = it)
                        drawCircle(color, radius = dotR, center = it)
                    }
                }
                series(PulseColor) { it.pulse }
                series(DiaColor) { it.diastolic }
                series(SysColor) { it.systolic }

                // HH:mm label on each reading, just above its SYS point. Horizontal when the step between
                // readings is wide enough, otherwise rotated; labels that would still collide are skipped until zoomed in.
                val sample = measurer.measure("00:00", timeStyle)
                val minStep = model.points.minOfOrNull { HistoryGraphData.stepPx(dayW, it.dayCount, pad) } ?: dayW
                val horizontal = HistoryGraphData.labelsFitHorizontally(minStep, sample.size.width.toFloat())
                val minSpacing = if (horizontal) sample.size.width + 4f else sample.size.height + 2f
                val shown = HistoryGraphData.pickTimeLabels(xs, minSpacing)
                val gap = 8.dp.toPx()
                model.points.forEachIndexed { i, p ->
                    if (!shown[i]) return@forEachIndexed
                    val layout = measurer.measure(p.timeLabel, timeStyle)
                    val x = xs[i]
                    val yTop = yOf(p.labelValue ?: model.yMax) - gap
                    if (horizontal) {
                        drawText(layout, topLeft = Offset(x - layout.size.width / 2f, yTop - layout.size.height))
                    } else {
                        rotate(-90f, pivot = Offset(x, yTop)) {
                            drawText(layout, topLeft = Offset(x, yTop - layout.size.height / 2f))
                        }
                    }
                }
            }
        }
    }
}
