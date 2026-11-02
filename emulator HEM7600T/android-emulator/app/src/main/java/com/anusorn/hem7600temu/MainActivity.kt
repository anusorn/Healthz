// Native UI requirement: Compose Material 3, dynamic colour (Android 12+), edge-to-edge.
package com.anusorn.hem7600temu

import android.Manifest
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    private lateinit var peripheral: BpPeripheral
    private val askPerms = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        peripheral = BpPeripheral(this)
        if (Build.VERSION.SDK_INT >= 31) askPerms.launch(arrayOf(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN))
        setContent {
            val dark = isSystemInDarkTheme(); val ctx = LocalContext.current
            val scheme = when {
                Build.VERSION.SDK_INT >= 31 -> if (dark) dynamicDarkColorScheme(ctx) else dynamicLightColorScheme(ctx)
                dark -> darkColorScheme() else -> lightColorScheme()
            }
            MaterialTheme(colorScheme = scheme) {
                val log by peripheral.log
                var running by remember { mutableStateOf(false) }
                Scaffold(topBar = { @OptIn(ExperimentalMaterial3Api::class) TopAppBar(title = { Text("HEM-7600T Emulator") }) }) { pad ->
                    Column(Modifier.padding(pad).padding(16.dp).fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(BpPeripheral.NAME, style = MaterialTheme.typography.titleMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Button(onClick = { peripheral.start(); running = true }, enabled = !running) { Text("Start") }
                            OutlinedButton(onClick = { peripheral.stop(); running = false }, enabled = running) { Text("Stop") }
                        }
                        Card(Modifier.fillMaxWidth()) { Text(log.joinToString("\n"), Modifier.padding(12.dp), style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
        }
    }

    override fun onDestroy() { peripheral.stop(); super.onDestroy() }
}
