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
import com.anusorn.omronbp.core.ConnectionPhase
import com.anusorn.omronbp.core.DeviceInfo
import com.anusorn.omronbp.core.GraphReading
import com.anusorn.omronbp.core.HistoryGraphData
import com.anusorn.omronbp.core.HistoryGraphModel
import com.anusorn.omronbp.core.ReadingOrder
import com.anusorn.omronbp.data.AppDb
import com.anusorn.omronbp.data.ReadingEntity
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.LocalDateTime

/** One day group in the history list. */
data class DayGroup(val dayKey: String, val label: String, val items: List<ReadingEntity>, val avgSys: Double, val avgDia: Double)

/**
 * Holds BLE status/phase and the day-grouped history from Room.
 * Auto-reconnect runs only while the app is in the foreground; [onAppBackground] stops it.
 */
class BpViewModel(app: Application) : AndroidViewModel(app) {
    private val dao = AppDb.get(app).readings()
    val status = MutableStateFlow("พร้อม")
    val phase = MutableStateFlow(ConnectionPhase.IDLE)
    val connectedDevice = MutableStateFlow<DeviceInfo?>(null)

    private val readings: StateFlow<List<ReadingEntity>> = dao.all()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    /** Readings grouped by local day (newest day first, newest reading first); Room re-emits on every insert. */
    val groups: StateFlow<List<DayGroup>> = readings.map(::group)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    /** Chronological graph model (oldest to newest) for systolic, diastolic and pulse. */
    val graph: StateFlow<HistoryGraphModel> = readings.map { list ->
        HistoryGraphData.build(list.map { GraphReading(it.measuredAt, it.systolic, it.diastolic, it.pulse) })
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), HistoryGraphData.build(emptyList()))

    private val ble = BleClient(
        context = app,
        onStatus = { status.value = it },
        onPhase = { phase.value = it },
        onDevice = { connectedDevice.value = it },
        onReading = ::save,
    )

    /** Starts (or resumes) scanning and auto-reconnect for a foreground session. */
    fun scan() = ble.startSession()

    /** Stops BLE activity until the user taps Scan or the app returns to the foreground. */
    fun stop() { ble.stopSession() }

    /** Called from MainActivity when the process enters the foreground: start auto-reconnect. */
    fun onAppForeground() { ble.startSession() }

    /** Called when the app goes to the background or is closed: stop scan, GATT and retries. */
    fun onAppBackground() { ble.stopSession() }

    /** Converts a parsed reading to an entity (ISO 8601 dates + device) and stores it (duplicates ignored). */
    private fun save(r: BPReading, device: DeviceInfo) {
        val now = LocalDateTime.now()
        val e = ReadingEntity(
            measuredAt = BPDate.store(r.timestamp ?: now), receivedAt = BPDate.store(now),
            systolic = r.systolicMmHg, diastolic = r.diastolicMmHg, map = r.mapMmHg,
            pulse = r.pulse, userId = r.userId, status = r.status,
            deviceName = device.name, deviceModel = device.model, deviceAddress = device.address,
        )
        viewModelScope.launch { dao.insert(e) }
    }

    /** Releases BLE resources. */
    override fun onCleared() { ble.close() }

    companion object {
        /**
         * Groups readings by day key and computes averages. Newest first everywhere: rows are ordered by the
         * parsed measurement time ([ReadingOrder]), so the latest measurement is always the top line of the
         * top (newest) day, whatever order rows were inserted, imported or synced in.
         */
        fun group(list: List<ReadingEntity>): List<DayGroup> =
            ReadingOrder.newestFirst(list, { it.measuredAt }, { it.receivedAt }, { it.id })
                .groupBy { BPDate.parse(it.measuredAt)?.let(BPDate::dayKey) ?: "?" }
                .map { (k, items) ->
                    val label = BPDate.parse(items.first().measuredAt)?.let { BPDate.display(it).substring(0, 10) } ?: k
                    DayGroup(k, label, items,
                        items.mapNotNull { it.systolic }.average().takeIf { !it.isNaN() } ?: 0.0,
                        items.mapNotNull { it.diastolic }.average().takeIf { !it.isNaN() } ?: 0.0)
                }.sortedWith(compareBy<DayGroup> { it.dayKey == "?" }.thenByDescending { it.dayKey })
    }
}
