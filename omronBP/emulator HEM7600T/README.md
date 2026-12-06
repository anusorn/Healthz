# emulator HEM7600T — fake Omron HEM-7600T for testing without the real cuff

All emulators advertise **`BLESmart_HEM7600T-EMU`** with the Blood Pressure service **0x1810**:
`0x2A35` Blood Pressure Measurement (indicate) and `0x2A49` Feature (read → `27 00`).
After a central subscribes they send a normal-range reading with flags **0x1E**
(mmHg + timestamp + pulse + user ID + status) every 5 s.

| File | Platform | Role |
|---|---|---|
| `omron_emulator.py` | Windows / Linux (bless) | real GATT peripheral (primary path) |
| `requirements-dev.txt` | — | `bless`, `pytest` |
| `mock_pipeline_test.py` | any (no radio) | fallback: emulator packets → Windows app parser → SQLite → chart |
| `macos_emulator.swift` | macOS | CBPeripheralManager emulator (`swift macos_emulator.swift`) |
| `macos_emulator_pyobjc.py` | macOS | same, in PyObjC |
| `android-emulator/` | Android phone | Compose app, BluetoothLeAdvertiser + BluetoothGattServer |

## 1. Windows / Linux (bless)
```powershell
cd "emulator HEM7600T"
py -m pip install -r requirements-dev.txt          # see note below for Python 3.12/3.13
py omron_emulator.py --count 3 --interval 5      # terminal 1
py ..\Windows\omron_bp_windows.py                # terminal 2 (or another PC), press Scan
```
Windows needs an adapter whose driver supports the **peripheral role** (GATT server + advertising).
A PC usually **cannot see its own advertisement**, so the app should run on a *different* machine/adapter.
Alternatives if loopback fails (see TEST_RESULTS.md): a second USB BLE dongle, the Mac emulator below,
nRF Connect / LightBlue on a phone as the peripheral, or a Linux VM with BlueZ and USB passthrough of a dongle.

**Installing bless on Windows (Python ≥ 3.12):** bless 0.2.6 needs `bleak_winrt` (no wheels for 3.12+), and
bless 0.3.0 pins `winrt-*==2.0.0b1` which conflicts with current bleak. What worked on ThinkingMachine (Python 3.12 venv):
```powershell
py -3.12 -m venv "$env:USERPROFILE\bless-venv"
& "$env:USERPROFILE\bless-venv\Scripts\python.exe" -m pip install "bleak==0.22.3" pywin32 git+https://github.com/gwangyi/pysetupdi
& "$env:USERPROFILE\bless-venv\Scripts\python.exe" -m pip install --no-deps "bless==0.3.0" "bleak==1.1.1"
& "$env:USERPROFILE\bless-venv\Scripts\python.exe" omron_emulator.py
```
(bless on Python 3.13 failed to import: `No module named 'bleak_winrt'`.)

Fallback without radio: `py -m pytest mock_pipeline_test.py`

## 2. macOS + Pythonista test (Mac as the fake cuff)
1. Mac: turn Bluetooth on. System Settings › Privacy & Security › Bluetooth → allow **Terminal**.
2. `cd "emulator HEM7600T" && swift macos_emulator.swift 3`
   (or `pip3 install pyobjc-framework-CoreBluetooth && python3 macos_emulator_pyobjc.py 3`)
   → prints `ADVERTISING BLESmart_HEM7600T-EMU`.
3. iPhone: open `iOS/omron_bp_pythonista.py` in Pythonista, press **Scan**.
4. Expected: status shows found → connected; after ~5 s the reading (e.g. 112/72, pulse 68) appears,
   colour “ปกติ”; a new row is in `~/Documents/bp_readings.db` (Pythonista Documents); the chart/table update.
   After 3 readings the Mac emulator stops advertising and removes the service → the app shows a disconnect and rescans.
5. The same works with the SwiftUI app (`iOS/OmronBP`) on iPhone/Mac (the Mac app cannot connect to an emulator on the same Mac).

## 3. Android phone
See `android-emulator/README.md`. Android Studio's virtual-device Bluetooth (netsim) cannot reach real PCs/phones.
