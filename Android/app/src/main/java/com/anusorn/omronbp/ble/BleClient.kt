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
import android.os.ParcelUuid
import com.anusorn.omronbp.core.BPParser
import com.anusorn.omronbp.core.BPReading
import java.util.UUID

/** GATT client: scans for the HEM-7600T, connects and enables indications on 0x2A35. */
@SuppressLint("MissingPermission") // permissions are requested by MainActivity before any call
class BleClient(
    private val context: Context,
    private val onStatus: (String) -> Unit,
    private val onReading: (BPReading) -> Unit,
) {
    companion object {
        val BP_SERVICE: UUID = UUID.fromString("00001810-0000-1000-8000-00805f9b34fb")
        val BP_MEASUREMENT: UUID = UUID.fromString("00002a35-0000-1000-8000-00805f9b34fb")
        val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }

    private val adapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    private var gatt: BluetoothGatt? = null
    private var scanning = false

    /** Scan callback: connects to the first device advertising 0x1810 or named like the HEM-7600T. */
    private val scanCallback = object : ScanCallback() {
        /** Called for every advertisement that passes the filter. */
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val name = result.scanRecord?.deviceName ?: result.device.name ?: ""
            val hasService = result.scanRecord?.serviceUuids?.contains(ParcelUuid(BP_SERVICE)) == true
            if (hasService || name.contains("HEM", true) || name.contains("BLESmart", true)) {
                stopScan()
                connect(result.device)
            }
        }

        /** Reports scan failures to the UI. */
        override fun onScanFailed(errorCode: Int) { onStatus("Scan failed: $errorCode") }
    }

    /** Starts a BLE scan (no filter so devices without the UUID in the advert are also seen). */
    fun startScan() {
        val scanner = adapter?.bluetoothLeScanner ?: return onStatus("Bluetooth is off")
        if (scanning) return
        scanning = true
        onStatus("Scanning for HEM-7600T...")
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanner.startScan(null, settings, scanCallback)
    }

    /** Stops an active scan. */
    fun stopScan() {
        if (!scanning) return
        scanning = false
        adapter?.bluetoothLeScanner?.stopScan(scanCallback)
    }

    /** Opens a GATT connection to the given device. */
    private fun connect(device: BluetoothDevice) {
        onStatus("Connecting to ${device.address}...")
        gatt = device.connectGatt(context, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
    }

    /** Closes the connection and stops scanning. */
    fun close() {
        stopScan()
        gatt?.close()
        gatt = null
    }

    /** GATT callback: discovery, CCCD write and indications. */
    private val gattCallback = object : BluetoothGattCallback() {
        /** Starts service discovery once connected; reports disconnects. */
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                onStatus("Connected, discovering services...")
                g.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                onStatus("Disconnected")
                g.close()
                if (gatt == g) gatt = null
            }
        }

        /** Enables indications on 0x2A35 by writing 0x0200 to its CCCD (0x2902). */
        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            val ch = g.getService(BP_SERVICE)?.getCharacteristic(BP_MEASUREMENT)
                ?: return onStatus("Service 0x1810 / 0x2A35 not found")
            g.setCharacteristicNotification(ch, true)
            val cccd = ch.getDescriptor(CCCD) ?: return onStatus("CCCD 0x2902 not found")
            val value = BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
            if (Build.VERSION.SDK_INT >= 33) {
                g.writeDescriptor(cccd, value)
            } else {
                @Suppress("DEPRECATION")
                cccd.value = value
                @Suppress("DEPRECATION")
                g.writeDescriptor(cccd)
            }
            onStatus("Waiting for readings...")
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
        BPParser.parse(value)?.let(onReading) ?: onStatus("Unparseable payload (${value.size} bytes)")
    }
}
