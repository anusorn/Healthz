# Android BLE peripheral emulator (HEM-7600T)

A single-Activity Kotlin/Compose app that turns an Android phone into a fake Omron HEM-7600T:

* `BluetoothLeAdvertiser` → local name `BLESmart_HEM7600T-EMU`, service UUID `0x1810`
* `BluetoothGattServer` → `0x2A35` Blood Pressure Measurement (indicate + CCCD `0x2902`), `0x2A49` Feature (read `27 00`)
* After a central enables indications it sends a normal-range reading (flags `0x1E`) every 5 s. **Stop** closes the server so the app sees a disconnect.

## Build / run
Open this folder in Android Studio, or `gradlew.bat :app:assembleDebug` (JDK 17 + Android SDK with platform 36),
then `adb install app\build\outputs\apk\debug\app-debug.apk` on a **real phone**
(Android 8+, BLE advertising support), grant *Nearby devices* permission, press **Start**, then scan from the Windows app,
Pythonista, or the SwiftUI app.

## Limits
* Android Studio's emulator (netsim / Bluetooth emulation, API 33+) only connects virtual devices **to each other**; it cannot
  advertise to a real PC/Mac/iPhone. Use a physical phone to test the real apps.
* `adapter.name` changes the phone's Bluetooth name while the app runs (needed to advertise the local name).
* There is no full Android **reader** app yet — see `Android/ANDROID_PLAN.md`; only the pure-Kotlin core exists.
* Built on ThinkingMachine (AGP 8.13.1, Kotlin 2.2.21, Gradle 9.3.1) → `app-debug.apk`; not yet installed/run on a phone (see TEST_RESULTS.md).
