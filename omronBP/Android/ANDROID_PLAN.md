# แผนพัฒนาแอป Android สำหรับ Omron HEM-7600T

> สถานะปัจจุบัน: มีเฉพาะ **core แบบ Kotlin ล้วน** (`Android/core`) พร้อม unit test (JUnit 5) — ยังไม่มีแอปอ่านค่าแบบเต็ม
> ส่วน peripheral emulator สำหรับทดสอบอยู่ที่ `emulator HEM7600T/android-emulator/`

## 1. เลือก UI: Jetpack Compose (แนะนำ)
ใช้ **Jetpack Compose + Material 3** แทน XML Views เพราะ
- เป็นแนวทางหลักของ Google ในปัจจุบัน โค้ดสั้นกว่า และแนวคิด state → UI ตรงกับ SwiftUI ในฝั่ง iOS ทำให้ย้าย logic จาก `BPViewModel` ได้เกือบตรงตัว
- รองรับ **dynamic colour** (Material You, Android 12+), dark mode และ **edge-to-edge** (`enableEdgeToEdge()`) ได้ทันที = หน้าตา native
- ทำ list ที่มีหัวข้อวัน (`stickyHeader`) และ `Spacer(Modifier.height(12.dp))` คั่นระหว่างวันได้ง่าย
- ทดสอบ UI ได้ด้วย `compose-ui-test`

## 2. BLE API (android.bluetooth)
- สแกน: `BluetoothLeScanner.startScan()` กรองด้วย `ScanFilter` ชื่อขึ้นต้น `BLESmart_` / มี `7600` หรือ service UUID `0x1810`
- เชื่อมต่อ: `device.connectGatt(ctx, false, callback, TRANSPORT_LE)` → `discoverServices()`
- เปิด indicate ของ `0x2A35`: `setCharacteristicNotification(ch, true)` แล้วเขียน descriptor **CCCD `0x2902`** = `ENABLE_INDICATION_VALUE` (`02 00`)
- รับค่าใน `onCharacteristicChanged(gatt, ch, value)` (API 33+) → ส่งให้ `BPParser.parse(value)`
- อ่าน `0x2A49` (Feature) ได้ตามต้องการ; ครั้งแรกต้องจับคู่ (bond) ตามขั้นตอนใน README ของเครื่อง
- ทำงานใน foreground เท่านั้นในเวอร์ชันแรก; หลุดการเชื่อมต่อ → สแกนใหม่อัตโนมัติ (เหมือน Windows/Pythonista)

## 3. สิทธิ์ (AndroidManifest)
```xml
<uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.INTERNET" /> <!-- เฉพาะเมื่อเปิด Google Sheets sync -->
```
ขอสิทธิ์ runtime `BLUETOOTH_SCAN` + `BLUETOOTH_CONNECT` (Android 12+) ก่อนกด Scan

## 4. จัดเก็บข้อมูล: Room
- `@Entity readings` คอลัมน์เดียวกับ SQLite ของ Python/GRDB: `ts` (ISO 8601 พร้อม offset เช่น `2026-11-02T22:51:00+07:00`), `systolic`, `diastolic`, `map`, `pulse`, `unit`, `user_id`, `status`, `received_at`, `synced`
- `UNIQUE(ts, systolic, diastolic)` + `@Insert(onConflict = IGNORE)` ป้องกันค่าซ้ำเมื่อเครื่องส่งประวัติซ้ำ
- Migration 1→2 เพิ่ม `synced INTEGER NOT NULL DEFAULT 0`; อ่านแถวเก่ารูปแบบ `yyyy-MM-dd HH:mm:ss` ได้ (`BPDate.parse`)

## 5. กราฟ: Vico หรือ Canvas
- **Vico** (`com.patrykandpatrick.vico:compose-m3`) ทำ column chart แบบ Material 3 ได้เร็ว
- ถ้าต้องการแถบพื้นหลังสลับสีรายวันและป้ายวันกึ่งกลางบล็อกแบบเดียวกับ Windows/iOS ให้วาดเองด้วย **Compose `Canvas`** โดยใช้ตำแหน่งจาก `DayLayout.compute()` (มีแล้วใน core, `DAY_GAP` = 1 cluster)
- ป้ายแกน X: `dd/MM/yy\nHH:mm` (`BPDate.chartLabel`), เส้นอ้างอิง 120/80 แบบเส้นประ, สี SY/DI/HR ตาม `BPLevel`

## 6. รายงาน + ซูม
- สร้าง PDF ด้วย `android.graphics.pdf.PdfDocument`, แสดงด้วย **`PdfRenderer`** → Bitmap ใน `Image` + `Modifier.transformable` (pinch) และปุ่ม −/+/100%/Fit
- ใช้ `ZoomState` จาก core (25%–400%, ทีละ ×1.25) — มี stub ใน `core/.../Features.kt`

## 7. Google Sheets (ทางเลือก)
- SQLite/Room เป็นแหล่งข้อมูลหลัก; แถว `synced = 0` จะถูกส่งซ้ำจนสำเร็จ (WorkManager)
- OAuth ผู้ใช้ (Google Identity / AuthorizationClient) scope `drive.file` + `spreadsheets` โปรเจกต์ client เดียวกับทุกแพลตฟอร์ม
- หา/สร้างไฟล์ชื่อ `Omron HEM-7600T BP Readings` (ซ้ำ → เลือก createdTime เก่าสุด `SheetsMapping.pickOldest`), แท็บ `readings` เรียงเก่า→ใหม่ ไม่มีแถวว่าง, แท็บ `daily_summary` ใช้ QUERY
- ห้าม commit `client_secret*.json`, `token.json`

## 8. โครงสร้างไฟล์
```
Android/
├── ANDROID_PLAN.md
├── settings.gradle.kts
├── core/                      # Kotlin/JVM ล้วน — มีแล้ว + JUnit 5
│   ├── build.gradle.kts
│   └── src/main/kotlin/com/anusorn/omronbp/core/
│       ├── BPParser.kt        # SFLOAT, parse 0x2A35, encode (ใช้ในเทสต์/emulator)
│       ├── BPLevel.kt         # ต่ำ/ปกติ/ค่อนข้างสูง/สูง + สี
│       └── Features.kt        # BPDate, DayLayout, ZoomState, SheetsMapping
└── app/                       # (ยังไม่ทำ) Compose app
    └── src/main/java/com/anusorn/omronbp/
        ├── MainActivity.kt    # enableEdgeToEdge + dynamic colour theme
        ├── ble/BleManager.kt
        ├── data/{ReadingEntity,ReadingDao,AppDatabase}.kt
        ├── sync/SheetsSync.kt
        ├── ui/{MainScreen,ReadingCard,BPChart,HistoryList,ReportViewer}.kt
        └── BPViewModel.kt
```

## 9. จับคู่ logic กับเวอร์ชัน Python / Swift
| Python (`omron_bp_pythonista.py` / `omron_bp_windows.py`) | Swift (`iOS/OmronBP`) | Kotlin |
|---|---|---|
| `sfloat`, `parse_bpm` | `BPParser.sfloat/parse` | `BPParser.sfloat/parse` (core) |
| `bp_level` | `BPLevel` | `BPLevel.of` (core) |
| `ts_store/ts_parse/ts_display/ts_chart` | `BPDate` | `BPDate` (core) |
| `compute_bar_positions` | `DayLayout` | `DayLayout.compute` (core) |
| `ZoomState` | `ZoomState` | `ZoomState` (core) |
| `db_init/db_save/recent` (sqlite3) | `ReadingStore` (GRDB) | Room DAO |
| delegate / `BLEWorker` | `BLEManager` | `BleManager` (BluetoothGatt) |
| `sheets_sync` | `SheetsSync` | `SheetsSync` + WorkManager |

## 10. ลำดับการทำงาน
1. ✅ core Kotlin + unit test (`gradle :core:test`)
2. สร้างโมดูล `app` (Compose M3, dynamic colour, edge-to-edge) + ขอสิทธิ์ BLE
3. `BleManager`: scan → connect → CCCD 0x2902 → รับค่า → reconnect; ทดสอบกับ `emulator HEM7600T/android-emulator` บนมือถืออีกเครื่อง
4. Room + migration + กันค่าซ้ำ
5. หน้าจอ: ค่าล่าสุด, กราฟ (Canvas + DayLayout), รายการ 10 ค่าล่าสุดแยกวัน (Spacer 12.dp)
6. รายงาน PDF + PdfRenderer + ซูม
7. Google Sheets sync (ทางเลือก)
8. ทดสอบกับเครื่องจริง HEM-7600T
