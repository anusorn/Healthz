/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.anusorn.omronbp.ble.BleClient
import com.anusorn.omronbp.core.BPDate
import com.anusorn.omronbp.core.BPReading
import com.anusorn.omronbp.data.AppDb
import com.anusorn.omronbp.data.ReadingEntity
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import java.time.LocalDateTime

/** One day group in the history list. */
data class DayGroup(val dayKey: String, val label: String, val items: List<ReadingEntity>, val avgSys: Double, val avgDia: Double)

/** Holds BLE status and the day-grouped history from Room. */
class BpViewModel(app: Application) : AndroidViewModel(app) {
    private val dao = AppDb.get(app).readings()
    val status = MutableStateFlow("Idle")

    /** Readings grouped by local day (newest day first). */
    val groups: StateFlow<List<DayGroup>> = dao.all().map(::group)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    private val ble = BleClient(app, { status.value = it }, ::save)

    /** Starts scanning/connecting. */
    fun scan() = ble.startScan()

    /** Stops BLE activity. */
    fun stop() { ble.close(); status.value = "Stopped" }

    /** Converts a parsed reading to an entity (ISO 8601 dates) and stores it. */
    private fun save(r: BPReading) {
        val now = LocalDateTime.now()
        val e = ReadingEntity(
            measuredAt = BPDate.store(r.timestamp ?: now), receivedAt = BPDate.store(now),
            systolic = r.systolicMmHg, diastolic = r.diastolicMmHg, map = r.mapMmHg,
            pulse = r.pulse, userId = r.userId, status = r.status,
        )
        viewModelScope.launch { dao.insert(e) }
        status.value = "Got %.0f/%.0f".format(r.systolicMmHg ?: 0.0, r.diastolicMmHg ?: 0.0)
    }

    /** Releases BLE resources. */
    override fun onCleared() { ble.close() }

    companion object {
        /** Groups readings by day key and computes averages. */
        fun group(list: List<ReadingEntity>): List<DayGroup> =
            list.groupBy { BPDate.parse(it.measuredAt)?.let(BPDate::dayKey) ?: "?" }
                .map { (k, items) ->
                    val label = BPDate.parse(items.first().measuredAt)?.let { BPDate.display(it).substring(0, 10) } ?: k
                    DayGroup(k, label, items,
                        items.mapNotNull { it.systolic }.average().takeIf { !it.isNaN() } ?: 0.0,
                        items.mapNotNull { it.diastolic }.average().takeIf { !it.isNaN() } ?: 0.0)
                }.sortedByDescending { it.dayKey }
    }
}
