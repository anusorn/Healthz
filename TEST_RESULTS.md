# Test results — 2026-11-02 (Asia/Bangkok, UTC+7)

Machines: **ThinkingMachine** (Windows, Python 3.13.1, JDK 17, Intel Wireless Bluetooth AX201-class adapter, Android SDK present)
and the agent's Linux box (Python 3, Swift 5.10.1, Kotlin 2.0.21/JDK 17). The Mac (M1.local) was **offline**.

## Summary

| Platform | Suite | Where | Result |
|---|---|---|---|
| Windows Python | `Windows/tests/` (test_windows.py + test_features.py) | ThinkingMachine + Linux | **78 passed**, 0 failed |
| Pythonista script | `tests/test_pythonista.py` (stubs `cb`/`ui`/`objc_util`) | ThinkingMachine + Linux | **73 passed**, 0 failed |
| Emulator pipeline (no radio) | `emulator HEM7600T/mock_pipeline_test.py` | ThinkingMachine + Linux | **4 passed**, 0 failed |
| **Python total** | `pytest Windows/tests tests "emulator HEM7600T/mock_pipeline_test.py"` | ThinkingMachine (pytest 9.2.0, matplotlib 3.11.2, bleak 3.0.2) | **155 passed**, 0 failed |
| Swift core (`BPCore`) | `iOS/OmronBP` `swift test` — BPParserTests 9, BPLevelTests 3, CoreFeatureTests 6 | Linux, Swift 5.10.1 | **18 passed**, 0 failed |
| Swift app-level (`ReadingStoreTests`, SwiftUI/CoreBluetooth/GRDB/PDFKit) | Xcode `OmronBPTests` | — | **not run** (needs Xcode on the Mac) |
| Kotlin core | `Android` `gradlew :core:test` (JUnit 5) — BPParserTest 11, BPLevelTest 1, FeaturesTest 4 | ThinkingMachine, Gradle 9.3.1 | **16 passed**, 0 failed |
| Kotlin core | same sources via kotlinc + junit-platform-console-standalone 1.11.3 | Linux | **16 passed**, 0 failed |
| Android peripheral emulator app | `gradlew :app:assembleDebug` | ThinkingMachine | **built** `app-debug.apk` (10.3 MB); not installed/run |

Python compile: every `*.py` in the repo passes `py_compile` on Python 3.13.1 (ThinkingMachine) and on the Linux box.
The Thai-glyph `UserWarning`s from the headless chart test are expected (tests use matplotlib's default DejaVu font;
the app switches to Tahoma/Leelawadee UI at runtime).

## BLE loopback on ThinkingMachine (bless → bleak on the same PC)

* `Get-PnpDevice -Class Bluetooth`: `Intel(R) Wireless Bluetooth(R)` (USB VID_8087&PID_0026), status OK; `bthserv` running.
* WinRT `BluetoothAdapter`: LE = True, central = True, **peripheral role = True**, advertisement offload = True, extended advertising = True.
* bless with **Python 3.13**: `bless 0.2.6` imports `bleak_winrt` → `ModuleNotFoundError: No module named 'bleak_winrt'`
  (bleak-winrt has no 3.12+/3.13 wheels; building from source failed). `bless 0.3.0` cannot be resolved (pins `winrt-*==2.0.0b1`, Python < 3.13).
* bless in a **Python 3.12 venv** (`bless 0.3.0 --no-deps`, bleak 1.1.1, winrt 2.3.0, pysetupdi from GitHub): emulator ran:
  `ADVERTISING BLESmart_HEM7600T-EMU`, then `SENT 1 … SENT 8` (`update_value=True`, packets `1e…` = flags 0x1E), `STOPPED`, no errors.
* Simultaneous bleak scan from the app's Python (3.13, bleak 3.0.2) on the same adapter for 25 s: **`NOT FOUND`** — Windows does not
  report the PC's own advertisement to its own scanner, so connect/subscribe could not be exercised. This is the expected same-adapter limitation.

**Result: emulator advertising works; end-to-end loopback on one adapter does not.** Alternatives:
1. A second USB BLE dongle (one adapter per role; Windows only uses one radio at a time, so run the emulator in a Linux VM with the dongle passed through, or on another PC).
2. The Mac as the peripheral: `swift "emulator HEM7600T/macos_emulator.swift"` (pending, Mac offline).
3. A phone as the peripheral: `emulator HEM7600T/android-emulator` APK on the Nothing Phone (1), or nRF Connect (Android) / LightBlue (iOS) GATT server configured with 0x1810 / 0x2A35 indicate.
4. Linux VM with BlueZ + USB passthrough of a dongle, running `omron_emulator.py` (bless BlueZ backend).

## Pending / not verified

| Item | Why |
|---|---|
| macOS emulator (`macos_emulator.swift`, `macos_emulator_pyobjc.py`) | Mac offline; CoreBluetooth not available on Linux, so not even type-checked. **Has not run.** |
| Pythonista end-to-end with the Mac emulator (found → connected → reading → row in `~/Documents/bp_readings.db`) | Needs the Mac + iPhone |
| Xcode build of `iOS/OmronBP/OmronBP.xcodeproj` (iOS + macOS), `OmronBPTests` incl. `ReadingStoreTests` | Needs Xcode; only `project.pbxproj` structure was validated (parses, no dangling IDs) and the platform-independent core compiled/tested with SwiftPM on Linux |
| SwiftUI views, BLEManager, GRDB store, PDFKit report, SheetsSync | Not compilable on Linux |
| Windows Tk UI interactive run (vista theme, DPI, report viewer zoom) | Tests are headless; no GUI session was driven |
| Real Google Sheets API calls / Apps Script `Code.gs` deployment | Tests use a mocked HTTP layer; no credentials used or committed. `Code.gs` syntax-checked with Node only |
| Android emulator app on a device | APK built but not installed; Android Studio's virtual Bluetooth (netsim) cannot reach a real PC/phone |
| Android reader app (Compose) | Not written yet — see `Android/ANDROID_PLAN.md` |
| Real Omron HEM-7600T | Not available in this session |

## How to re-run
```powershell
cd C:\Users\anuso\omron-bp
py -m pip install pytest matplotlib bleak
$env:MPLBACKEND="Agg"; py -m pytest Windows/tests tests "emulator HEM7600T/mock_pipeline_test.py"
cd Android; .\gradlew.bat :core:test          # JAVA_HOME = JDK 17
cd "..\emulator HEM7600T\android-emulator"; .\gradlew.bat :app:assembleDebug
```
```bash
cd iOS/OmronBP && swift test        # BPCore only (Linux or macOS)
```

## C# / WPF (Windows-CSharp/OmronBP) — 2026-11-03

- SDK: .NET 8.0.427 (dotnet-install.ps1 -> %LOCALAPPDATA%\Microsoft\dotnet; winget install was waiting on UAC)
- `dotnet publish -c Release -r win-x64 --self-contained false`: **success** -> `OmronBP\bin\Release\net8.0-windows10.0.19041.0\win-x64\publish\OmronBP.exe`
- `dotnet test`: **28 passed, 0 failed** (ParserTests 25, EmulatorPipelineTests 3)
  - Emulator payloads come live from `omron_emulator.py --dump 8` (new mock mode, seed 7600); a fallback copy is checked byte-for-byte against it.
- Launch test: the window "Omron HEM-7600T" opened, stayed up 6 s, then was killed. No errors.
- Real BLE loopback (bless emulator + `OmronBP.exe --scan 40` on the same adapter): the emulator advertised and sent 8 indications (update_value=True), but the app **did not discover it** (readings=0). Same-adapter limitation, as with bleak.
