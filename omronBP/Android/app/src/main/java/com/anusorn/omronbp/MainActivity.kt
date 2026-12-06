/*
 * Omron HEM-7600T blood pressure reader for Android (package com.anusorn.omronbp).
 * Testing is done via virtual Bluetooth with the emulator in "emulator HEM7600T/android-emulator"
 * (a second phone advertising service 0x1810 and indicating 0x2A35), not with a real monitor.
 */
package com.anusorn.omronbp

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.anusorn.omronbp.ui.BpViewModel
import com.anusorn.omronbp.ui.HistoryScreen

/**
 * Entry activity: requests Bluetooth permissions, hosts the Compose UI, and ties the BLE
 * auto-reconnect session to the process lifecycle (start on ON_START, stop on ON_STOP).
 */
class MainActivity : ComponentActivity() {
    private val vm: BpViewModel by viewModels()

    /** Runtime permission launcher; starts a foreground session when everything is granted. */
    private val permLauncher = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        if (res.values.all { it }) vm.scan() else vm.status.value = "ไม่ได้รับอนุญาตให้ใช้บลูทูธ"
    }

    /**
     * Process-level observer so scanning/reconnect run only while the app is in the foreground.
     * Kept as a separate object so ComponentActivity's onCreate/onDestroy stay unambiguous.
     */
    private val processObserver = object : DefaultLifecycleObserver {
        /** When the app comes to the foreground, resume scanning / auto-reconnect. */
        override fun onStart(owner: LifecycleOwner) {
            if (hasPermissions()) vm.onAppForeground() else scanWithPermissions()
        }

        /** When the app goes to the background, stop scanning, close GATT and cancel retries. */
        override fun onStop(owner: LifecycleOwner) {
            vm.onAppBackground()
        }
    }

    /** Permissions needed for this Android version. */
    private fun neededPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    /** True when every BLE permission for this Android version has been granted. */
    private fun hasPermissions(): Boolean = neededPermissions().all {
        ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
    }

    /** Requests missing permissions, or starts the session directly if all are granted. */
    private fun scanWithPermissions() {
        val missing = neededPermissions().filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) vm.scan() else permLauncher.launch(missing.toTypedArray())
    }

    /** Sets up the Compose content and observes the process lifecycle. */
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ProcessLifecycleOwner.get().lifecycle.addObserver(processObserver)
        setContent {
            MaterialTheme {
                val status by vm.status.collectAsStateWithLifecycle()
                val phase by vm.phase.collectAsStateWithLifecycle()
                val groups by vm.groups.collectAsStateWithLifecycle()
                val graph by vm.graph.collectAsStateWithLifecycle()
                val connectedDevice by vm.connectedDevice.collectAsStateWithLifecycle()
                HistoryScreen(status, phase, groups, graph, connectedDevice, ::scanWithPermissions, vm::stop)
            }
        }
    }

    /** Drops the process-lifecycle observer so a destroyed activity cannot restart a session. */
    override fun onDestroy() {
        ProcessLifecycleOwner.get().lifecycle.removeObserver(processObserver)
        super.onDestroy()
    }
}
