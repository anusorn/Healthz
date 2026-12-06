/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp.ble

import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import com.anusorn.omronbp.core.BPParser
import com.anusorn.omronbp.core.BPReading
import com.anusorn.omronbp.core.ConnectionPhase
import com.anusorn.omronbp.core.DeviceInfo
import com.anusorn.omronbp.core.ReconnectPolicy
import java.util.UUID

/**
 * GATT client: while a foreground session is active, scans continuously, connects to the
 * HEM-7600T, enables indications on 0x2A35, and on any drop (including GATT 133) closes the
 * GATT then rescans / reconnects with backoff. Scanning respects Android's ~5 startScan
 * calls per 30 seconds and restarts a scan with a watchdog so OEM timeouts cannot stall it.
 */
@SuppressLint("MissingPermission") // permissions are requested by MainActivity before any call
class BleClient(
    private val context: Context,
    private val onStatus: (String) -> Unit,
    private val onPhase: (ConnectionPhase) -> Unit = {},
    private val onDevice: (DeviceInfo?) -> Unit = {},
    private val onReading: (BPReading, DeviceInfo) -> Unit,
) {
    companion object {
        val BP_SERVICE: UUID = UUID.fromString("00001810-0000-1000-8000-00805f9b34fb")
        val BP_MEASUREMENT: UUID = UUID.fromString("00002a35-0000-1000-8000-00805f9b34fb")
        val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        val DIS_SERVICE: UUID = UUID.fromString("0000180a-0000-1000-8000-00805f9b34fb")
        val MODEL_NUMBER: UUID = UUID.fromString("00002a24-0000-1000-8000-00805f9b34fb")
    }

    private val adapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    private val handler = Handler(Looper.getMainLooper())
    private val policy = ReconnectPolicy()

    private var gatt: BluetoothGatt? = null
    private var lastDevice: BluetoothDevice? = null
    private var scanning = false
    private var scanStartedAt = 0L
    private var active = false
    private var retryPosted = false
    private var preferDirectReconnect = true
    private var phase = ConnectionPhase.IDLE
    private var lastAdvertisedName: String? = null
    private var currentDevice: DeviceInfo? = null
    private var cccdArmed = false

    /** Scan callback: connects to the first device advertising 0x1810 or named like the HEM-7600T. */
    private val scanCallback = object : ScanCallback() {
        /** Called for every advertisement that passes the filter. */
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            handler.post {
                if (!active) return@post
                if (phase == ConnectionPhase.CONNECTING || phase == ConnectionPhase.CONNECTED) return@post
                val name = result.scanRecord?.deviceName ?: result.device.name ?: ""
                val hasService = result.scanRecord?.serviceUuids?.contains(ParcelUuid(BP_SERVICE)) == true
                if (hasService || name.contains("HEM", true) || name.contains("BLESmart", true)) {
                    lastDevice = result.device
                    lastAdvertisedName = name.ifBlank { null }
                    connect(result.device)
                }
            }
        }

        /** Schedules a retry after a scan failure; never gives up while the session is active. */
        override fun onScanFailed(errorCode: Int) {
            handler.post {
                scanning = false
                if (!active) return@post
                val delay = policy.delayForScanFailure(errorCode)
                setPhase(ConnectionPhase.RECONNECTING, "กำลังเชื่อมต่อใหม่... สแกนไม่สำเร็จ ($errorCode) อีก ${secs(delay)} วิ")
                scheduleRetry(delay)
            }
        }
    }

    /** Starts (or resumes) a foreground session: scan, connect, and keep retrying on drops. */
    fun startSession() {
        handler.post {
            if (active) return@post
            active = true
            policy.resetBackoff()
            preferDirectReconnect = true
            beginScan()
        }
    }

    /** Stops scanning, closes GATT and cancels retries. Used on background, Stop, and teardown. */
    fun stopSession() {
        handler.post { shutdown("หยุดแล้ว") }
    }

    /** Alias used by older call sites that only wanted a one-shot scan. */
    fun startScan() = startSession()

    /** Alias for [stopSession]. */
    fun close() = stopSession()

    /** True while the foreground auto-reconnect session is running. */
    fun isSessionActive(): Boolean = active

    /** Stops everything immediately. Must run on the main handler. */
    private fun shutdown(status: String) {
        active = false
        retryPosted = false
        handler.removeCallbacksAndMessages(null)
        stopScan()
        closeGatt()
        currentDevice = null
        onDevice(null)
        setPhase(ConnectionPhase.IDLE, status)
    }

    /** Starts or restarts a BLE scan, waiting if Android's 5-starts-per-30s throttle would fire. */
    private fun beginScan() {
        if (!active) return
        retryPosted = false
        val scanner = adapter?.bluetoothLeScanner
        if (adapter == null || adapter?.isEnabled != true || scanner == null) {
            val delay = policy.nextBackoffMs()
            setPhase(ConnectionPhase.RECONNECTING, "บลูทูธปิดอยู่ จะลองใหม่ใน ${secs(delay)} วิ")
            scheduleRetry(delay)
            return
        }
        val wait = policy.msUntilNextScanAllowed()
        if (wait > 0L) {
            setPhase(ConnectionPhase.SCANNING, "กำลังสแกน... รอ ${secs(wait)} วิเพื่อไม่ให้ระบบจำกัดการสแกน")
            scheduleRetry(wait)
            return
        }
        stopScan()
        policy.noteScanStart()
        scanning = true
        scanStartedAt = policy.nowMs()
        setPhase(ConnectionPhase.SCANNING, "กำลังสแกน...")
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanner.startScan(null, settings, scanCallback)
        handler.postDelayed({
            if (active && scanning && policy.shouldRestartScan(scanStartedAt)) {
                stopScan()
                beginScan()
            }
        }, ReconnectPolicy.SCAN_WATCHDOG_MS)
    }

    /** Stops an active scan. */
    private fun stopScan() {
        if (!scanning) return
        scanning = false
        runCatching { adapter?.bluetoothLeScanner?.stopScan(scanCallback) }
    }

    /** Opens a GATT connection to the given device and arms a connect timeout. */
    private fun connect(device: BluetoothDevice) {
        if (!active) return
        stopScan()
        handler.removeCallbacksAndMessages(null)
        retryPosted = false
        closeGatt()
        cccdArmed = false
        val name = lastAdvertisedName ?: device.name
        currentDevice = DeviceInfo.resolve(name, null, device.address)
        onDevice(currentDevice)
        setPhase(ConnectionPhase.CONNECTING, "กำลังเชื่อมต่อกับ ${currentDevice?.label ?: device.address}...")
        gatt = device.connectGatt(context, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
        handler.postDelayed({
            if (!active) return@postDelayed
            if (phase == ConnectionPhase.CONNECTING) {
                closeGatt()
                onDrop("หมดเวลาเชื่อมต่อ")
            }
        }, ReconnectPolicy.CONNECT_TIMEOUT_MS)
    }

    /** Closes the current GATT object without touching the session flags. */
    private fun closeGatt() {
        cccdArmed = false
        val g = gatt
        gatt = null
        if (g != null) {
            runCatching { g.disconnect() }
            runCatching { g.close() }
        }
    }

    /** After a drop, either retries the last device once or rescans, with backoff. */
    private fun onDrop(reason: String) {
        if (!active) {
            setPhase(ConnectionPhase.IDLE, "ขาดการเชื่อมต่อ")
            return
        }
        closeGatt()
        stopScan()
        val delay = policy.nextBackoffMs()
        setPhase(ConnectionPhase.RECONNECTING, "กำลังเชื่อมต่อใหม่... $reason อีก ${secs(delay)} วิ")
        scheduleRetry(delay) {
            if (!active) return@scheduleRetry
            val device = lastDevice
            if (preferDirectReconnect && device != null) {
                preferDirectReconnect = false
                connect(device)
            } else {
                preferDirectReconnect = true
                beginScan()
            }
        }
    }

    /** Posts a single retry runnable, replacing any previous one. */
    private fun scheduleRetry(delayMs: Long, block: () -> Unit = { if (active) beginScan() }) {
        handler.removeCallbacksAndMessages(null)
        retryPosted = true
        handler.postDelayed({
            retryPosted = false
            block()
        }, delayMs)
    }

    /** Updates the phase and the human-readable status string together. */
    private fun setPhase(p: ConnectionPhase, status: String) {
        phase = p
        onPhase(p)
        onStatus(status)
    }

    /** Formats a delay for the status line. */
    private fun secs(ms: Long) = maxOf(1L, (ms + 500) / 1000)

    /** GATT callback: discovery, CCCD write, indications, and drop handling. */
    private val gattCallback = object : BluetoothGattCallback() {
        /** Starts service discovery once connected; closes and retries on errors or disconnects. */
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            handler.post {
                if (g != gatt && gatt != null) {
                    runCatching { g.close() }
                    return@post
                }
                if (!active) {
                    runCatching { g.close() }
                    if (gatt == g) gatt = null
                    return@post
                }
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    policy.resetBackoff()
                    preferDirectReconnect = true
                    handler.removeCallbacksAndMessages(null)
                    retryPosted = false
                    val dev = currentDevice?.label?.let { " · $it" } ?: ""
                    setPhase(ConnectionPhase.CONNECTED, "เชื่อมต่อแล้ว$dev กำลังค้นหาบริการ...")
                    g.discoverServices()
                } else {
                    // Includes GATT 133 and any other status, plus a clean remote disconnect
                    // (Omron often drops after it has indicated stored readings).
                    val reason = when {
                        status == ReconnectPolicy.GATT_ERROR_133 -> "ข้อผิดพลาด GATT 133"
                        status != BluetoothGatt.GATT_SUCCESS -> "ข้อผิดพลาด GATT $status"
                        else -> "ขาดการเชื่อมต่อ"
                    }
                    closeGatt()
                    onDrop(reason)
                }
            }
        }

        /** Discovers 0x1810, reads Model Number 0x2A24 when present, then enables 0x2A35 indications. */
        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            handler.post {
                if (g != gatt) return@post
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    closeGatt()
                    onDrop("ค้นหาบริการไม่สำเร็จ ($status)")
                    return@post
                }
                if (g.getService(BP_SERVICE)?.getCharacteristic(BP_MEASUREMENT) == null) {
                    closeGatt()
                    onDrop("ไม่พบบริการ 0x1810 / 0x2A35")
                    return@post
                }
                val modelChar = g.getService(DIS_SERVICE)?.getCharacteristic(MODEL_NUMBER)
                if (modelChar != null) {
                    @Suppress("DEPRECATION")
                    val ok = g.readCharacteristic(modelChar)
                    if (ok) return@post
                }
                enableIndications(g)
            }
        }

        /** Applies a Model Number 0x2A24 value (UTF-8) and then enables indications. */
        private fun handleModelRead(g: BluetoothGatt, uuid: UUID, value: ByteArray, status: Int) {
            if (g != gatt) return
            if (uuid == MODEL_NUMBER && status == BluetoothGatt.GATT_SUCCESS) {
                val model = value.toString(Charsets.UTF_8).trim().trim(' ')
                val prev = currentDevice
                currentDevice = DeviceInfo.resolve(prev?.name, model.ifBlank { null }, prev?.address ?: lastDevice?.address)
                onDevice(currentDevice)
            }
            enableIndications(g)
        }

        /** Android 13+ characteristic read callback. */
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
            handler.post { handleModelRead(g, c.uuid, value, status) }
        }

        /** Pre-Android 13 characteristic read callback. */
        @Deprecated("Deprecated in API 33")
        @Suppress("DEPRECATION")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            if (Build.VERSION.SDK_INT < 33) {
                handler.post { handleModelRead(g, c.uuid, c.value ?: ByteArray(0), status) }
            }
        }

        /** Enables indications on 0x2A35 by writing 0x0200 to its CCCD (0x2902). Idempotent per connection. */
        private fun enableIndications(g: BluetoothGatt) {
            if (!active || g != gatt || cccdArmed) return
            val ch = g.getService(BP_SERVICE)?.getCharacteristic(BP_MEASUREMENT)
            if (ch == null) {
                closeGatt()
                onDrop("ไม่พบบริการ 0x1810 / 0x2A35")
                return
            }
            g.setCharacteristicNotification(ch, true)
            val cccd = ch.getDescriptor(CCCD)
            if (cccd == null) {
                closeGatt()
                onDrop("ไม่พบ CCCD 0x2902")
                return
            }
            val value = BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
            val ok = if (Build.VERSION.SDK_INT >= 33) {
                g.writeDescriptor(cccd, value) == BluetoothGatt.GATT_SUCCESS
            } else {
                @Suppress("DEPRECATION")
                cccd.value = value
                @Suppress("DEPRECATION")
                g.writeDescriptor(cccd)
            }
            if (!ok) {
                closeGatt()
                onDrop("เขียน CCCD ไม่สำเร็จ")
                return
            }
            cccdArmed = true
            val dev = currentDevice?.label?.let { " · $it" } ?: ""
            setPhase(ConnectionPhase.CONNECTED, "เชื่อมต่อแล้ว$dev รอรับค่า...")
        }

        /** Retries if the CCCD indication write failed. */
        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            handler.post {
                if (g != gatt) return@post
                if (d.uuid != CCCD) return@post
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    closeGatt()
                    onDrop("เขียน CCCD ไม่สำเร็จ ($status)")
                } else {
                    val dev = currentDevice?.label?.let { " · $it" } ?: ""
                    setPhase(ConnectionPhase.CONNECTED, "เชื่อมต่อแล้ว$dev รอรับค่า...")
                }
            }
        }

        /** Android 13+ indication callback. */
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            handle(c.uuid, value)
        }

        /** Pre-Android 13 indication callback. */
        @Deprecated("Deprecated in API 33")
        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < 33) handle(c.uuid, c.value ?: return)
        }
    }

    /** Parses a 0x2A35 payload with the core BPParser and forwards it. */
    private fun handle(uuid: UUID, value: ByteArray) {
        if (uuid != BP_MEASUREMENT) return
        handler.post {
            BPParser.parse(value)?.let { reading ->
                val info = currentDevice ?: DeviceInfo()
                onReading(reading, info)
                val dev = info.label.let { if (it == DeviceInfo.UNKNOWN) "" else " · $it" }
                setPhase(
                    ConnectionPhase.CONNECTED,
                    "เชื่อมต่อแล้ว$dev · ได้ %.0f/%.0f".format(reading.systolicMmHg ?: 0.0, reading.diastolicMmHg ?: 0.0),
                )
            } ?: onStatus("เชื่อมต่อแล้ว · อ่านค่าไม่ได้ (${value.size} ไบต์)")
        }
    }
}
