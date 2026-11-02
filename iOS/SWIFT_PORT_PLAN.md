# แผนพอร์ต Omron HEM-7600T เป็นแอป Swift (iOS)

## 1. สถาปัตยกรรม
| ส่วน | Pythonista | Swift |
|---|---|---|
| บลูทูธ | `cb` | Core Bluetooth (`CBCentralManager`, `CBPeripheral`) |
| หน้าจอ | `ui` | SwiftUI + Swift Charts (iOS 16+) |
| ฐานข้อมูล | `sqlite3` | GRDB.swift (แนะนำ) หรือ SQLite3 C API |
| สถานะ | ตัวแปรใน `App` | `ObservableObject` / `@Observable` |

รูปแบบ MVVM:
- `BLEManager` สแกน เชื่อมต่อ subscribe 0x2A35 และสแกนใหม่เองหลังเครื่องตัดการเชื่อมต่อ
- `BPParser` เป็นฟังก์ชันล้วน แปลง `Data` เป็น `BPReading`
- `ReadingStore` บันทึกและดึงค่าจาก SQLite
- `BPViewModel` รวมสามตัวบน ส่งค่าให้ View
- Views: `ContentView`, `ReadingCard`, `BPChartView`, `HistoryListView`

## 2. สร้างโปรเจกต์ Xcode
1. Xcode > New Project > iOS App, Interface: SwiftUI, Language: Swift ชื่อ `OmronBP`
2. Deployment target iOS 16 ขึ้นไป (ใช้ Swift Charts)
3. File > Add Package Dependencies > `https://github.com/groue/GRDB.swift`
4. Info.plist เพิ่ม `NSBluetoothAlwaysUsageDescription`
5. Signing: ใช้ Apple ID ฟรีติดตั้งบนเครื่องตัวเองได้ (ต้องติดตั้งใหม่ทุก 7 วัน) หรือ Developer Program ปีละ $99
6. Background (ไม่บังคับ): Signing & Capabilities > Background Modes > Uses Bluetooth LE accessories

ไฟล์ที่ต้องมี:
```
OmronBP/
├── OmronBPApp.swift
├── Models/BPReading.swift
├── BLE/BLEManager.swift
├── BLE/BPParser.swift
├── Data/ReadingStore.swift
├── ViewModels/BPViewModel.swift
├── Views/ContentView.swift
├── Views/ReadingCard.swift
├── Views/BPChartView.swift
├── Views/HistoryListView.swift
├── Assets.xcassets (ไอคอนแอป)
└── Info.plist
OmronBPTests/BPParserTests.swift
```

## 3. ย้าย logic จาก omron_bp_pythonista.py
| Python | Swift |
|---|---|
| `NAME_KEYS`, UUID 1810/2A35/2A49 | ค่าคงที่ `CBUUID` ใน `BLEManager` และสแกนแบบกรอง service 0x1810 |
| `sfloat()` | `BPParser.sfloat(_ raw: UInt16) -> Double?` |
| `parse_bpm()` (Flags, timestamp, pulse, user ID, status) | `BPParser.parse(_ data: Data) -> BPReading?` |
| `to_mmhg()` | computed property ใน `BPReading` |
| `fmt()` คำเตือน status | `BPReading.warnings: [String]` |
| `bp_level()` ต่ำ/ปกติ/ค่อนข้างสูง/สูง | `enum BPLevel` พร้อมสี |
| `db_init/db_save/recent` (UNIQUE + INSERT OR IGNORE) | `ReadingStore` ด้วย GRDB migration และ `insert(onConflict: .ignore)` |
| `OmronDelegate` | `CBCentralManagerDelegate` + `CBPeripheralDelegate` |
| `rescan()` | ใน `didDisconnectPeripheral` สั่ง `scanForPeripherals` ใหม่ถ้ายังเปิดสแกนอยู่ |
| `Chart.draw()` (สี legend ตัวเลขบนแท่ง SY/DI/HR เส้น 120/80) | `BPChartView` ใช้ `BarMark` + `.annotation` + `RuleMark` |
| ปุ่ม Scan/Stop และ Data/Graph | `Button` และ `Picker(.segmented)` |

เพิ่มเติมที่ Swift ทำได้แต่ Pythonista ทำไม่ได้: เขียน Current Time (0x2A2B) ตั้งเวลาเครื่องได้ด้วย `writeValue`

## 4. ลำดับงาน
1. `BPParser` + unit test (ใช้ชุดทดสอบเดียวกับ test_parser.py)
2. `ReadingStore`
3. `BLEManager` ทดสอบกับเครื่องจริง
4. SwiftUI หน้าหลัก + กราฟ + รายการ
5. ไอคอน ติดตั้งลง iPhone

หมายเหตุ: ต้องใช้ Mac ที่มี Xcode ในการ build


## หมายเหตุ

แอป native (SwiftUI, iOS 16+ / macOS 13+) อยู่ใน `iOS/OmronBP` แล้ว — เปิด `iOS/OmronBP/OmronBP.xcodeproj` (หรือ `xcodegen` จาก `project.yml`) ดูรายละเอียดใน `ARCHITECTURE.md`.
