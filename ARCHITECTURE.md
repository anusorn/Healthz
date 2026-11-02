# Architecture — Omron HEM-7600T BP reader

| Folder | What |
|---|---|
| `Windows/` | Python 3 desktop app: tkinter/ttk UI + embedded matplotlib, bleak BLE on a background asyncio thread, SQLite |
| `iOS/omron_bp_pythonista.py` | Pythonista (iPhone/iPad) script: `cb` BLE, `ui`, SQLite |
| `iOS/OmronBP/` | Native multiplatform SwiftUI app (iOS 16+, macOS 13+): Core Bluetooth, GRDB, Swift Charts, PDFKit |
| `Android/` | `ANDROID_PLAN.md` (Thai) + pure-Kotlin `core` with JUnit 5 tests; Compose app not written yet |
| `emulator HEM7600T/` | Fake HEM-7600T peripherals (bless, macOS CoreBluetooth, Android) + no-radio pipeline test |
| `docs/google_sheets/Code.gs` | Apps Script fallback for Sheets sync |
| `tests/` | Pythonista tests (stubs `cb`/`ui`) |

Shared pipeline on every platform:
`scan (BLESmart_/7600, 0x1810) → connect → indicate 0x2A35 (CCCD 0x2902) → parse (SFLOAT, flags) → SQLite (UNIQUE ts/sys/dia, INSERT OR IGNORE) → UI + chart → optional Google Sheets`.

Shared logic and where it lives:

| Concern | Windows | Pythonista | Swift (`BPCore`) | Kotlin core |
|---|---|---|---|---|
| Parser | `parse_bpm`, `sfloat` | same (NaN instead of None) | `BPParser` | `BPParser` |
| Level/colours | `bp_level` | `bp_level` | `BPLevel` | `BPLevel` |
| Dates | `ts_*` | `ts_*` | `BPDate` | `BPDate` |
| Day layout | `compute_bar_positions` | same | `DayLayout` | `DayLayout` |
| Zoom | `zoom_state.ZoomState` | `ZoomState` | `ZoomState` | `ZoomState` |
| Sheets mapping | `sheets_sync` | `sheets_payload` (Apps Script) | `SheetsMapping`/`SheetsSync` | `SheetsMapping` |

## Native UI

Every UI file starts with a `Native UI requirement` comment.

**Windows (tkinter/ttk).** `enable_dpi_awareness()` calls `SetProcessDpiAwareness(2)` (per-monitor; fallback `SetProcessDPIAware`) before Tk starts, so text is sharp at 125/150 %. ttk widgets only, `vista` theme when available (platform default elsewhere); the named Tk fonts are switched to **Segoe UI**; window/canvas backgrounds use system colours (`SystemButtonFace`); the only custom colours are the BP-level tags and chart bars. Graph/Data share one window (toggle button); the report opens in a separate Toplevel.

**SwiftUI (iOS/iPadOS/macOS).**
- Uses only system components: `NavigationSplitView` on macOS and iPad (sidebar = history, detail = reading + chart/report), `NavigationStack` on iPhone, segmented `Picker`, `List(.insetGrouped)`, `ProgressView`, `Label` with SF Symbols (`heart.text.square`, `antenna.radiowaves.left.and.right`, `chart.bar.xaxis`, `doc.richtext`).
- Dynamic Type text styles only, with no fixed font sizes.
- Semantic colours: `.primary`, `.secondary`, `Color(.secondarySystemBackground)` / `NSColor.windowBackgroundColor`.
- Dark mode is automatic.
- macOS has menu commands Cmd +/−/0 for zoom.

**Android (plan + emulator app).** Compose Material 3 with `dynamicLightColorScheme`/`dynamicDarkColorScheme` on Android 12+ (static M3 scheme below), `enableEdgeToEdge()`, `Scaffold` + `TopAppBar`. Standard `Button`/`OutlinedButton`/`Card`.

**Pythonista.** Uses the native `ui` module controls (`ui.Button`, `ui.TableView`, `ui.ScrollView`), with system fonts and the system background.

## Dates

- **Stored:** ISO 8601 with offset, e.g. `2026-11-02T22:51:00+07:00`, for both the cuff timestamp and `received_at`. Legacy rows written as `yyyy-mm-dd HH:MM:SS` are still parsed (treated as local time), so old databases keep working without a rewrite. Sorting uses the parsed value.
- **UI:** `dd/mm/yyyy HH:mm` (local time zone).
- **Chart X labels:** `dd/mm/yy\nHH:mm` on every platform (matplotlib, Pythonista Chart, Swift Charts, Kotlin `BPDate.chartLabel`).
- **Google Sheets:** `dd/mm/yyyy hh:mm:ss`, written as real dates (USER_ENTERED).

## Day grouping

- `compute_bar_positions(day_counts)` is pure and tested on all platforms. Readings of one day sit side by side, one CLUSTER (= 1.0, the SY/DI/HR bar triple) apart. Between days there is an extra `DAY_GAP` = one cluster width.
- Each day block gets an alternating light background band (`axvspan` / `RectangleMark`) and its date label centred under the block. Per-reading tick labels show the time.
- **Lists:**
  - Pythonista: a `📅 dd/mm/yyyy` header row, then the readings, then a blank spacer row.
  - Windows: Treeview `sep` rows carrying the date.
  - SwiftUI: one `Section` per day with `insetGrouped`, plus `listSectionSpacing` on iOS 17.
  - Compose (plan): `stickyHeader` + `Spacer(12.dp)`.
- Google Sheets is **not** grouped: it stays flat (see below).

## Zoom report viewer

- `ZoomState`: 25 %–400 %, ×1.25 per step, `reset()` = 100 %, `fit_width(content, viewport, margin)`, and every value is clamped. It is identical on every platform and unit-tested.
- **Windows:** `report_viewer.generate_report` writes `report/report.pdf` (matplotlib `PdfPages`, 10 readings per page) plus `page-N.png`. `ReportViewer` (Toplevel) has a Canvas with both scrollbars and the buttons − / + / 100% / Fit. Zoom also works with Ctrl+wheel and Ctrl+= / Ctrl+−. Scaling uses Pillow `resize` when installed, otherwise tk `PhotoImage.zoom/subsample` with integer factors (`tk_zoom_factors`).
- **Pythonista:** renders the report into a `ui.ImageContext`, then shows it in `ScrollView` + `ImageView` with the same buttons.
- **SwiftUI:** `PDFKit.PDFView` (wrapped for UIKit and AppKit), `MagnificationGesture`, toolbar buttons, and Cmd +/−/0.
- **Android:** `PdfRenderer` stub planned in `ANDROID_PLAN.md`; `ZoomState` exists in the core.

## Google Sheets storage

**Source of truth.** SQLite (or GRDB/Room) is always the source of truth. Sheets is an optional mirror.
- A `synced INTEGER NOT NULL DEFAULT 0` column is added with a migration-safe `ALTER TABLE`: it runs only if the column is missing, and old rows start as unsynced.
- After every save, and on start-up, all `synced = 0` rows are sent oldest first, then marked synced. On a network or API failure they stay pending and are retried next time.

**Sheet.**
- Fixed name **`Omron HEM-7600T BP Readings`**.
- Tab `readings` holds one row per measurement, flat and oldest-first, with no blank or spacer rows.
- Tab `daily_summary` holds a `QUERY` formula giving the count and average SY/DI/HR per day.

**Find-or-create.**
1. Drive `files.list` with `name = '<SHEET_NAME>' and mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false`, ordered by `createdTime`.
2. If there are duplicates, the **oldest createdTime** wins (others are left untouched).
3. If none is found, create it, write the header, apply the date number format and add the `daily_summary` tab.
4. Cache the spreadsheet ID in `sheets_cache.json` (git-ignored).

**Column mapping (`readings`).**

| Col | Header | Value |
|---|---|---|
| A | วันที่และเวลาที่วัด | cuff timestamp (else received time), `dd/mm/yyyy hh:mm:ss` |
| B | received_at | when the app received it |
| C–E | systolic, diastolic, map | mmHg (kPa converted), 1 decimal max |
| F | pulse | bpm |
| G | unit | `mmHg` |
| H | user_id | cuff user 1/2 |
| I | status | raw status bit field |
| J | status_text | Thai warnings, e.g. `ขยับตัว, ชีพจรผิดจังหวะ` |

**Write path.**
- `values.append` with `valueInputOption=USER_ENTERED`, so dates and numbers are real types.
- Rows are sent sorted ascending. If any appended row is older than the last row already in the sheet (for example, cuff history downloaded late), a `sortRange` on A2:J by column A follows, so the tab stays chronological with no gaps.

**Auth.**
- OAuth **user** flow (installed app / loopback). Scopes: `https://www.googleapis.com/auth/drive.file` (the app only sees files it created) and `https://www.googleapis.com/auth/spreadsheets`.
- One Google Cloud OAuth client project is used for all platforms (Desktop client for Windows, iOS client for SwiftUI, Android client for Android).
- A service account is **not recommended**: the sheet would belong to the robot account, not the user.
- **Fallback:** Apps Script web app bound to the sheet (`docs/google_sheets/Code.gs`, shared-secret token). Pythonista uses it because it has no Google auth library.

**Quota.** About 60 write requests per minute per user. The app batches pending rows into one append (plus at most one sort), so normal use is far below that. On HTTP 429 the rows stay pending.

**Privacy.** Blood pressure is health data. The sheet lives in the user's own Drive, and `drive.file` limits the app to that one file. Do not share the sheet publicly. Revoke access at myaccount.google.com › Security › Third-party access. Turning sync off (`"enabled": false`) keeps everything local.

**Credentials.** `config.example.json` is committed. `config.json`, `client_secret*.json`, `token.json` and `sheets_cache.json` are git-ignored. Never commit them.

**Setup (Windows).**
1. In Google Cloud Console: create a project, enable the Drive API and the Sheets API, set up the OAuth consent screen (External, add yourself as a test user), then create an OAuth client ID of type *Desktop app* and download it as `Windows/client_secret.json`.
2. Run `py -m pip install -r Windows/requirements-sheets.txt`.
3. Copy `Windows/config.example.json` to `config.json` and set `"enabled": true`.
4. Start the app. A browser opens once for consent, and `token.json` is saved.
5. **Pythonista:** deploy `Code.gs` (see its header), then set `SHEETS_WEBAPP_URL` and `SHEETS_TOKEN` locally. Do not commit them.
