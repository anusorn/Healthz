/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.anusorn.omronbp.core.BPDate
import com.anusorn.omronbp.core.BPLevel
import com.anusorn.omronbp.data.ReadingEntity

/** Converts a "#rrggbb" hex string from BPLevel into a Compose colour. */
fun hexColor(hex: String) = Color(android.graphics.Color.parseColor(hex))

/** Main screen: status, scan/stop buttons and the day-grouped history. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HistoryScreen(status: String, groups: List<DayGroup>, onScan: () -> Unit, onStop: () -> Unit) {
    Scaffold(topBar = { TopAppBar(title = { Text("Omron HEM-7600T") }) }) { pad ->
        Column(Modifier.padding(pad).padding(12.dp)) {
            Text(status, style = MaterialTheme.typography.bodyMedium)
            Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onScan) { Text("Scan") }
                OutlinedButton(onClick = onStop) { Text("Stop") }
            }
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                groups.forEach { g ->
                    item(key = "h" + g.dayKey) { DayHeader(g) }
                    items(g.items, key = { it.id }) { ReadingRow(it) }
                }
            }
        }
    }
}

/** Day header: date, count and average, coloured by the average's BP level. */
@Composable
fun DayHeader(g: DayGroup) {
    val lvl = BPLevel.of(g.avgSys, g.avgDia)
    Surface(color = hexColor(lvl.hex).copy(alpha = 0.18f), modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Text("%s  ·  %d ครั้ง  ·  เฉลี่ย %.0f/%.0f".format(g.label, g.items.size, g.avgSys, g.avgDia),
            Modifier.padding(8.dp), style = MaterialTheme.typography.titleSmall)
    }
}

/** One reading row: dd/MM/yyyy HH:mm, values, pulse and a level-coloured dot. */
@Composable
fun ReadingRow(r: ReadingEntity) {
    val lvl = BPLevel.of(r.systolic, r.diastolic)
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(12.dp).background(hexColor(lvl.hex), CircleShape))
        Spacer(Modifier.width(8.dp))
        Text(BPDate.parse(r.measuredAt)?.let(BPDate::display) ?: r.measuredAt, Modifier.weight(1f))
        Text("%.0f/%.0f".format(r.systolic ?: 0.0, r.diastolic ?: 0.0), color = hexColor(lvl.hex))
        Spacer(Modifier.width(8.dp))
        Text(r.pulse?.let { "♥ %.0f".format(it) } ?: "", color = hexColor(BPLevel.PULSE_HEX))
    }
}
