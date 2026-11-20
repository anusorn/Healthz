/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import com.anusorn.omronbp.R
import com.anusorn.omronbp.core.BPDate
import com.anusorn.omronbp.core.BPLevel
import com.anusorn.omronbp.core.ConnectionPhase
import com.anusorn.omronbp.core.DeviceInfo
import com.anusorn.omronbp.core.HistoryGraphModel
import com.anusorn.omronbp.data.ReadingEntity

/** Converts a "#rrggbb" hex string from BPLevel into a Compose colour. */
fun hexColor(hex: String) = Color(android.graphics.Color.parseColor(hex))

/** Thai label for the current BLE session phase. */
fun phaseLabel(phase: ConnectionPhase): String = when (phase) {
    ConnectionPhase.IDLE -> "ว่าง"
    ConnectionPhase.SCANNING -> "กำลังสแกน"
    ConnectionPhase.CONNECTING -> "กำลังเชื่อมต่อ"
    ConnectionPhase.CONNECTED -> "เชื่อมต่อแล้ว"
    ConnectionPhase.RECONNECTING -> "กำลังเชื่อมต่อใหม่"
}

/** Colour for the phase chip. */
fun phaseColor(phase: ConnectionPhase): Color = when (phase) {
    ConnectionPhase.IDLE -> Color(0xFF7F8C8D)
    ConnectionPhase.SCANNING -> Color(0xFF2980B9)
    ConnectionPhase.CONNECTING -> Color(0xFFF39C12)
    ConnectionPhase.CONNECTED -> Color(0xFF27AE60)
    ConnectionPhase.RECONNECTING -> Color(0xFFE67E22)
}

/** Main screen: status, scan/stop, history graph and the day-grouped reading list. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HistoryScreen(
    status: String,
    phase: ConnectionPhase,
    groups: List<DayGroup>,
    graph: HistoryGraphModel,
    connectedDevice: DeviceInfo?,
    onScan: () -> Unit,
    onStop: () -> Unit,
) {
    Scaffold(topBar = { TopAppBar(title = { Text("Omron HEM-7600T") }) }) { pad ->
        Column(Modifier.padding(pad).padding(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                PhaseChip(phase)
                Column(Modifier.weight(1f)) {
                    Text(status, style = MaterialTheme.typography.bodyMedium)
                    val dev = connectedDevice?.label
                    if (dev != null) {
                        Text("เครื่อง: $dev", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onScan) { Text("สแกน") }
                OutlinedButton(onClick = onStop) { Text("หยุด") }
            }
            HistoryGraph(graph)
            // Newest reading is the first row of the first group. When a new measurement arrives the Room Flow
            // re-emits, and the list scrolls back to the top so the new value is visible on the top line.
            val listState = rememberLazyListState()
            val newestId = groups.firstOrNull()?.items?.firstOrNull()?.id
            LaunchedEffect(newestId) {
                if (newestId != null) listState.animateScrollToItem(0)
            }
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f).padding(top = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                groups.forEach { g ->
                    item(key = "h" + g.dayKey) { DayHeader(g) }
                    items(g.items, key = { it.id }) { ReadingRow(it) }
                }
            }
        }
    }
}

/** Small coloured status chip (scanning / connecting / connected / reconnecting). */
@Composable
fun PhaseChip(phase: ConnectionPhase) {
    val color = phaseColor(phase)
    Surface(color = color.copy(alpha = 0.18f), shape = MaterialTheme.shapes.small) {
        Text(
            phaseLabel(phase),
            Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            color = color,
            style = MaterialTheme.typography.labelMedium,
        )
    }
}

/** Day header: date, count and average, coloured by the average's BP level. */
@Composable
fun DayHeader(g: DayGroup) {
    val lvl = BPLevel.of(g.avgSys, g.avgDia)
    Surface(color = hexColor(lvl.hex).copy(alpha = 0.18f), modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Text(
            "%s  ·  %d ครั้ง  ·  เฉลี่ย %.0f/%.0f".format(g.label, g.items.size, g.avgSys, g.avgDia),
            Modifier.padding(8.dp),
            style = MaterialTheme.typography.titleSmall,
        )
    }
}

/** One reading row: dd/MM/yyyy HH:mm, device name/model, a small red bulb, values, pulse and a level-coloured dot. */
@Composable
fun ReadingRow(r: ReadingEntity) {
    val lvl = BPLevel.of(r.systolic, r.diastolic)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(12.dp).background(hexColor(lvl.hex), CircleShape))
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Text(BPDate.parse(r.measuredAt)?.let(BPDate::display) ?: r.measuredAt)
            val deviceLabel = DeviceInfo(r.deviceName, r.deviceModel, r.deviceAddress).label
            Text(deviceLabel, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Image(painterResource(R.drawable.ic_bulb), contentDescription = null, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(4.dp))
        Text("%.0f/%.0f".format(r.systolic ?: 0.0, r.diastolic ?: 0.0), color = hexColor(lvl.hex))
        Spacer(Modifier.width(8.dp))
        Text(r.pulse?.let { "♥ %.0f".format(it) } ?: "", color = hexColor(BPLevel.PULSE_HEX))
    }
}
