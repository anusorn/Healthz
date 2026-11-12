/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTransformGestures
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
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.anusorn.omronbp.core.GraphPoint
import com.anusorn.omronbp.core.HistoryGraphData
import com.anusorn.omronbp.core.HistoryGraphModel
import com.anusorn.omronbp.core.ZoomState
import kotlin.math.roundToInt

private val SysColor = Color(0xFFE74C3C)
private val DiaColor = Color(0xFF3498DB)
private val PulseColor = Color(0xFF95A5A6)
private val GridColor = Color(0xFFB0B0B0)
private val DividerColor = Color(0xFF333333)
private val AxisText = Color(0xFF555555)

/** History graph of systolic, diastolic and pulse on a calendar-time X axis, with scroll and pinch-zoom. */
@Composable
fun HistoryGraph(model: HistoryGraphModel, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth()) {
        Text("กราฟความดันและชีพจร", style = MaterialTheme.typography.titleSmall)
        if (model.isEmpty) {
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
            GraphCanvas(model)
        }
    }
}

/** Colour key for the three series; short labels that wrap instead of being truncated. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun GraphLegend() {
    FlowRow(
        Modifier.padding(top = 4.dp, bottom = 8.dp).fillMaxWidth(),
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

/** Scrollable, pinch-zoomable canvas: equal-width days, 2-hour grid, rotated HH:mm labels. */
@Composable
private fun GraphCanvas(model: HistoryGraphModel) {
    var pinch by remember { mutableFloatStateOf(1f) }
    val scale = pinch.coerceIn(ZoomState.MIN.toFloat(), ZoomState.MAX.toFloat())
    val scroll = rememberScrollState()
    val measurer = rememberTextMeasurer()
    val yLabelStyle = TextStyle(fontSize = 9.sp, color = AxisText)
    val dateStyle = TextStyle(fontSize = 11.sp, color = DividerColor, fontWeight = FontWeight.Bold)
    val timeStyle = TextStyle(fontSize = 9.sp, color = AxisText)
    val yAxisWidth = 36.dp
    val dayWidth = 200.dp
    val nDays = model.days.size.coerceAtLeast(1)
    val chartWidthDp = (dayWidth * nDays * scale).coerceAtLeast(200.dp)

    Row(Modifier.fillMaxWidth().height(260.dp)) {
        Canvas(Modifier.width(yAxisWidth).fillMaxHeight()) {
            val top = 22.dp.toPx()
            val bottom = size.height - 52.dp.toPx()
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
                .horizontalScroll(scroll)
                .pointerInput(nDays) {
                    detectTransformGestures { _, _, zoomChange, _ ->
                        pinch = (pinch * zoomChange).coerceIn(ZoomState.MIN.toFloat(), ZoomState.MAX.toFloat())
                    }
                },
        ) {
            Canvas(Modifier.width(chartWidthDp).fillMaxHeight()) {
                val left = 8.dp.toPx()
                val right = size.width - 8.dp.toPx()
                val top = 22.dp.toPx()
                val bottom = size.height - 52.dp.toPx()
                val plotH = (bottom - top).coerceAtLeast(1f)
                val plotW = (right - left).coerceAtLeast(1f)
                val xMax = model.xMax.let { if (it <= 0) 1.0 else it }
                val span = (model.yMax - model.yMin).let { if (it <= 0) 1.0 else it }
                fun yOf(v: Double): Float = top + ((model.yMax - v) / span * plotH).toFloat()
                fun xOf(x: Double): Float = left + (x / xMax * plotW).toFloat()

                val dash = PathEffect.dashPathEffect(floatArrayOf(8f, 8f), 0f)
                for (i in 0..4) {
                    val y = top + plotH * i / 4f
                    drawLine(GridColor.copy(alpha = 0.35f), Offset(left, y), Offset(right, y), 1f)
                }
                drawLine(DiaColor.copy(alpha = 0.5f), Offset(left, yOf(HistoryGraphData.REF_DIA)), Offset(right, yOf(HistoryGraphData.REF_DIA)), 1.5f, pathEffect = dash)
                drawLine(SysColor.copy(alpha = 0.5f), Offset(left, yOf(HistoryGraphData.REF_SYS)), Offset(right, yOf(HistoryGraphData.REF_SYS)), 1.5f, pathEffect = dash)

                // 11 faint two-hour gridlines inside each day, plus a bold divider at every day boundary.
                for (day in model.days) {
                    for (hour in HistoryGraphData.interiorHourTicks) {
                        val x = xOf(day.xStart + hour / 24.0)
                        drawLine(GridColor.copy(alpha = 0.35f), Offset(x, top), Offset(x, bottom), 1f)
                    }
                }
                for (i in 0..nDays) {
                    val x = xOf(i.toDouble())
                    drawLine(DividerColor, Offset(x, top - 4.dp.toPx()), Offset(x, bottom), 2.5f)
                }
                for (day in model.days) {
                    val layout = measurer.measure(day.dateLabel, dateStyle)
                    val x = xOf(day.xStart) + 4.dp.toPx()
                    drawText(layout, topLeft = Offset(x, 2.dp.toPx()))
                }

                fun series(color: Color, pick: (GraphPoint) -> Double?) {
                    val pts = model.points.mapNotNull { p -> pick(p)?.let { Offset(xOf(p.x), yOf(it)) } }
                    if (pts.isEmpty()) return
                    if (pts.size >= 2) {
                        val path = Path().apply {
                            moveTo(pts.first().x, pts.first().y)
                            pts.drop(1).forEach { lineTo(it.x, it.y) }
                        }
                        drawPath(path, color, style = Stroke(width = 3f, cap = StrokeCap.Round))
                    }
                    pts.forEach { drawCircle(color, radius = 5f, center = it) }
                }
                series(SysColor) { it.systolic }
                series(DiaColor) { it.diastolic }
                series(PulseColor) { it.pulse }

                val sample = measurer.measure("00:00", timeStyle)
                val minSpacing = sample.size.height + 6f
                val xs = model.points.map { xOf(it.x) }
                val shown = HistoryGraphData.pickTimeLabels(xs, minSpacing)
                val gap = 6.dp.toPx()
                model.points.forEachIndexed { i, p ->
                    if (!shown[i]) return@forEachIndexed
                    val layout = measurer.measure(p.timeLabel, timeStyle)
                    val x = xs[i]
                    rotate(-90f, pivot = Offset(x, bottom + gap)) {
                        drawText(
                            layout,
                            topLeft = Offset(x, bottom + gap - layout.size.height / 2f),
                        )
                    }
                }
            }
        }
    }
}
