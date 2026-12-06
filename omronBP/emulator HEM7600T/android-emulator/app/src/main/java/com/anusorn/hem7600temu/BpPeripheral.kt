package com.anusorn.hem7600temu

import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import java.util.Calendar
import java.util.UUID
import kotlin.random.Random

/** GATT server + advertiser mimicking an Omron HEM-7600T (Blood Pressure service 0x1810). */
@SuppressLint("MissingPermission")
class BpPeripheral(private val context: Context) {
    companion object {
        const val NAME = "BLESmart_HEM7600T-EMU"
        private fun uuid16(x: String) = UUID.fromString("0000$x-0000-1000-8000-00805f9b34fb")
        val BPS: UUID = uuid16("1810"); val BPM: UUID = uuid16("2a35"); val BPF: UUID = uuid16("2a49"); val CCCD: UUID = uuid16("2902")

        /** Flags 0x1E: timestamp + pulse + user + status, mmHg, SFLOAT exponent 0. */
        fun encode(sys: Int, dia: Int, pulse: Int, c: Calendar = Calendar.getInstance()): ByteArray {
            val b = ArrayList<Byte>(); b += 0x1E.toByte()
            fun p16(v: Int) { b += (v and 0xFF).toByte(); b += ((v shr 8) and 0xFF).toByte() }
            p16(sys); p16(dia); p16(dia + (sys - dia) / 3)
            p16(c.get(Calendar.YEAR))
            listOf(c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH), c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE), c.get(Calendar.SECOND)).forEach { b += it.toByte() }
            p16(pulse); b += 1; p16(0)
            return b.toByteArray()
        }
    }

    private val manager = context.getSystemService(BluetoothManager::class.java)
    private var server: BluetoothGattServer? = null
    private lateinit var measurement: BluetoothGattCharacteristic
    private val subscribers = mutableSetOf<BluetoothDevice>()
    private val handler = Handler(Looper.getMainLooper())
    private val logState = mutableStateOf(listOf<String>())
    val log: State<List<String>> get() = logState
    private fun log(s: String) { handler.post { logState.value = (logState.value + s).takeLast(14) } }

    private val advCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(s: AdvertiseSettings) = log("advertising $NAME")
        override fun onStartFailure(code: Int) = log("advertise failed: $code")
    }

    private val tick = object : Runnable {
        override fun run() {
            if (subscribers.isNotEmpty()) {
                val d = encode(Random.nextInt(108, 119), Random.nextInt(68, 79), Random.nextInt(62, 77))
                subscribers.forEach { dev ->
                    if (Build.VERSION.SDK_INT >= 33) server?.notifyCharacteristicChanged(dev, measurement, true, d)
                    else @Suppress("DEPRECATION") { measurement.value = d; server?.notifyCharacteristicChanged(dev, measurement, true) }
                }
                log("sent " + d.joinToString("") { "%02x".format(it) })
            }
            handler.postDelayed(this, 5000)
        }
    }

    private val callback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(d: BluetoothDevice, status: Int, state: Int) {
            log(if (state == BluetoothProfile.STATE_CONNECTED) "connected ${d.address}" else "disconnected ${d.address}")
            if (state != BluetoothProfile.STATE_CONNECTED) subscribers -= d
        }
        override fun onCharacteristicReadRequest(d: BluetoothDevice, id: Int, off: Int, c: BluetoothGattCharacteristic) {
            val v = if (c.uuid == BPF) byteArrayOf(0x27, 0x00) else ByteArray(0)
            server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, v.copyOfRange(minOf(off, v.size), v.size))
        }
        override fun onDescriptorWriteRequest(d: BluetoothDevice, id: Int, desc: BluetoothGattDescriptor, prep: Boolean, resp: Boolean, off: Int, value: ByteArray) {
            if (desc.uuid == CCCD) {
                if (value.contentEquals(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)) { subscribers += d; log("indications on") }
                else { subscribers -= d; log("indications off") }
            }
            if (resp) server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, value)
        }
        override fun onDescriptorReadRequest(d: BluetoothDevice, id: Int, off: Int, desc: BluetoothGattDescriptor) {
            val v = if (d in subscribers) BluetoothGattDescriptor.ENABLE_INDICATION_VALUE else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
            server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, 0, v)
        }
    }

    fun start() {
        val adapter = manager.adapter ?: return log("no Bluetooth adapter")
        adapter.name = NAME   // local name in the advertisement
        measurement = BluetoothGattCharacteristic(BPM, BluetoothGattCharacteristic.PROPERTY_INDICATE, 0).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        }
        val feature = BluetoothGattCharacteristic(BPF, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
        val svc = BluetoothGattService(BPS, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply { addCharacteristic(measurement); addCharacteristic(feature) }
        server = manager.openGattServer(context, callback).also { it.addService(svc) }
        adapter.bluetoothLeAdvertiser?.startAdvertising(
            AdvertiseSettings.Builder().setConnectable(true).setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).build(),
            AdvertiseData.Builder().setIncludeDeviceName(true).addServiceUuid(ParcelUuid(BPS)).build(), advCallback)
            ?: log("BLE advertising not supported on this device")
        handler.postDelayed(tick, 5000)
    }

    fun stop() {
        handler.removeCallbacks(tick)
        manager.adapter?.bluetoothLeAdvertiser?.stopAdvertising(advCallback)
        server?.close(); server = null; subscribers.clear(); log("stopped")
    }
}

