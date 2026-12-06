# HR Monitor

Flutter app (Android + Windows) that monitors heart rate (and HRV) from any Bluetooth LE
device that advertises the standard Heart Rate Service (0x180D).

- No device is preloaded: open the **Scan** page, pick your device and it is saved locally.
- Demo mode simulates two devices, so the app can be tried without hardware.
- Data is stored locally (SQLite) and can be exported as CSV.

## Build

```
flutter pub get
flutter test
flutter run -d windows        # or an Android device
```

### Android release signing

Create `android/key.properties` (git-ignored) with `storeFile`, `storePassword`, `keyAlias`
and `keyPassword`. Without it the release build falls back to the debug key.

### Windows installer

After `flutter build windows --release`, build the per-user installer with Inno Setup:

```
ISCC.exe /Oinstaller windows\installer\hr_monitor.iss
```
