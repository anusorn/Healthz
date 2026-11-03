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
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.anusorn.omronbp.ui.BpViewModel
import com.anusorn.omronbp.ui.HistoryScreen

/** Entry activity: requests Bluetooth permissions and hosts the Compose UI. */
class MainActivity : ComponentActivity() {
    private val vm: BpViewModel by viewModels()

    /** Runtime permission launcher; starts scanning when everything is granted. */
    private val permLauncher = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        if (res.values.all { it }) vm.scan() else vm.status.value = "Bluetooth permission denied"
    }

    /** Permissions needed for this Android version. */
    private fun neededPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    /** Requests missing permissions, or scans directly if all are granted. */
    private fun scanWithPermissions() {
        val missing = neededPermissions().filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) vm.scan() else permLauncher.launch(missing.toTypedArray())
    }

    /** Sets up the Compose content. */
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                val status by vm.status.collectAsStateWithLifecycle()
                val groups by vm.groups.collectAsStateWithLifecycle()
                HistoryScreen(status, groups, ::scanWithPermissions, vm::stop)
            }
        }
    }
}
