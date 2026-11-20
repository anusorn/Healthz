"""Omron HEM-7600T BLE reader สำหรับ Windows — หน้าจอ native tkinter (ttk)

NATIVE UI REQUIREMENT: ttk only, 'vista' theme on Windows (default theme elsewhere),
Segoe UI font, system colours, per-monitor DPI awareness (SetProcessDpiAwareness).

ใช้งาน:  python omron_bp_windows.py
- ปุ่ม Scan/Stop เริ่มหรือหยุดสแกนหาเครื่อง (bleak ทำงานใน asyncio loop บน thread แยก)
- ปุ่ม Data/Graph (ไอคอนแอป) ซ่อน/แสดงกราฟ สลับกับตารางประวัติ 10 ครั้งล่าสุด และจำสถานะไว้ใน ui_state.json
- กราฟ: แกน x ตามลำดับการวัดในแต่ละวัน (ไม่ใช่เวลา) เวลา HH:mm แสดงบนแต่ละครั้ง

จับคู่ครั้งแรก: ปิดเครื่อง แล้วกดปุ่ม Connection ค้าง 3-5 วินาทีจน P กะพริบ จากนั้นกด Scan
"""
import asyncio, os, sqlite3, struct, sys, threading
import tkinter as tk
from tkinter import ttk
from datetime import datetime

from bleak import BleakClient, BleakScanner

import sheets_sync

NAME_KEYS = ('7600', 'EVOLV', 'BLESMART', 'OMRON', 'BP7000')
BPS = '00001810-0000-1000-8000-00805f9b34fb'
BPM = '00002a35-0000-1000-8000-00805f9b34fb'
APP_DIR = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.path.join(APP_DIR, 'bp_readings.db')
UI_STATE_PATH = os.path.join(APP_DIR, 'ui_state.json')
ICON_ICO = os.path.join(APP_DIR, 'omronbp.ico')        # สร้างโดย tools/make_icons.py
ICON_PNG = os.path.join(APP_DIR, 'omronbp_icon.png')
BULB_PNG = os.path.join(APP_DIR, 'bulb.png')

def load_ui_state(path=None):
    """อ่านสถานะหน้าจอ (เช่น แสดงกราฟอยู่หรือไม่) ไฟล์หาย/เสีย = ค่าเริ่มต้น"""
    import json
    try:
        with open(path or UI_STATE_PATH, encoding='utf-8') as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}

def save_ui_state(state, path=None):
    import json
    try:
        with open(path or UI_STATE_PATH, 'w', encoding='utf-8') as f:
            json.dump(state, f)
    except OSError:
        pass

# ---------------- แปลงข้อมูล ----------------
def sfloat(raw):
    m = raw & 0x0FFF
    e = raw >> 12
    if m in (0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801):
        return None
    if m >= 0x0800: m -= 0x1000
    if e >= 0x8: e -= 0x10
    return m * (10 ** e)

def to_mmhg(v, unit):
    return None if v is None else (v * 7.50062 if unit == 'kPa' else v)

def parse_bpm(data):
    f = data[0]; i = 1
    unit = 'kPa' if f & 1 else 'mmHg'
    s, d, mp = struct.unpack_from('<HHH', data, i); i += 6
    r = {'systolic': to_mmhg(sfloat(s), unit), 'diastolic': to_mmhg(sfloat(d), unit),
         'map': to_mmhg(sfloat(mp), unit), 'timestamp': None, 'pulse': None,
         'user_id': None, 'status': None}
    if f & 0x02:
        y, mo, dd, h, mi, se = struct.unpack_from('<HBBBBB', data, i); i += 7
        try: r['timestamp'] = datetime(y, mo, dd, h, mi, se)
        except ValueError: pass
    if f & 0x04:
        r['pulse'] = sfloat(struct.unpack_from('<H', data, i)[0]); i += 2
    if f & 0x08:
        r['user_id'] = data[i]; i += 1
    if f & 0x10:
        r['status'] = struct.unpack_from('<H', data, i)[0]; i += 2
    return r

WARN = ((0x01, 'ขยับตัว'), (0x02, 'ผ้าพันแขนหลวม'), (0x04, 'ชีพจรผิดจังหวะ'), (0x20, 'ตำแหน่งวัดไม่ถูก'))

def fmt(r):
    n = lambda v: '-' if v is None else '%g' % round(v)
    out = 'ความดัน %s/%s mmHg  ชีพจร %s' % (n(r['systolic']), n(r['diastolic']), n(r['pulse']))
    if r['timestamp']: out += '  เวลา %s' % r['timestamp'].strftime('%d/%m/%Y %H:%M')
    w = [t for b, t in WARN if (r['status'] or 0) & b]
    if w: out += '  ⚠ ' + ', '.join(w)
    return out

# ---------------- วันที่/เวลา ----------------
# เก็บเป็น ISO 8601 พร้อม offset ท้องถิ่น เช่น 2026-11-02T22:51:00+07:00
# แถวเก่าที่เป็น 'YYYY-MM-DD HH:MM:SS' ยังอ่านได้ (ถือเป็นเวลาท้องถิ่น)
def ts_store(dt):
    return dt.astimezone().isoformat(timespec='seconds') if dt else None

def ts_parse(s):
    if not s: return None
    try:
        dt = datetime.fromisoformat(s)
    except ValueError:
        return None
    return dt if dt.tzinfo else dt.astimezone()

def ts_display(s):
    dt = ts_parse(s)
    return dt.strftime('%d/%m/%Y %H:%M') if dt else (s or '')

def ts_chart(s):
    dt = ts_parse(s)
    return dt.strftime('%d/%m/%y\n%H:%M') if dt else (s or '')

# ---------------- SQLite ----------------
def db_init():
    con = sqlite3.connect(DB_PATH)
    con.execute("""CREATE TABLE IF NOT EXISTS readings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        measured_at TEXT,
        received_at TEXT NOT NULL,
        systolic REAL, diastolic REAL, map REAL, pulse REAL,
        unit TEXT, user_id INTEGER, status INTEGER,
        UNIQUE(measured_at, systolic, diastolic, pulse))""")
    cols = [c[1] for c in con.execute('PRAGMA table_info(readings)')]
    if 'synced' not in cols:   # migration-safe: เพิ่มคอลัมน์สำหรับ Google Sheets sync
        con.execute('ALTER TABLE readings ADD COLUMN synced INTEGER NOT NULL DEFAULT 0')
    con.commit(); con.close()

def db_save(r):
    rd = lambda v: None if v is None else round(v, 1)
    con = sqlite3.connect(DB_PATH)
    cur = con.execute("""INSERT OR IGNORE INTO readings
        (measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status)
        VALUES (?,?,?,?,?,?,?,?,?)""",
        (ts_store(r['timestamp']), ts_store(datetime.now()),
         rd(r['systolic']), rd(r['diastolic']), rd(r['map']), rd(r['pulse']),
         'mmHg', r['user_id'], r['status']))
    con.commit(); saved = cur.rowcount; con.close()
    return saved

def recent(n=10):
    con = sqlite3.connect(DB_PATH)
    rows = con.execute("""SELECT measured_at, received_at, systolic, diastolic, pulse, status
        FROM readings ORDER BY COALESCE(measured_at, received_at) DESC LIMIT ?""", (n,)).fetchall()
    con.close()
    return rows

# ---------------- BLE ----------------
def is_omron(dev, adv):
    name = (dev.name or adv.local_name or '').upper()
    return any(k in name for k in NAME_KEYS) or BPS in [u.lower() for u in (adv.service_uuids or [])]

class BLEWorker:
    """รัน bleak ใน asyncio loop บน background thread ส่งข้อความกลับผ่าน callback"""
    def __init__(self, on_status, on_reading):
        self.on_status, self.on_reading = on_status, on_reading
        self.loop = asyncio.new_event_loop()
        threading.Thread(target=self.loop.run_forever, daemon=True).start()
        self.task = None

    @property
    def running(self):
        return self.task is not None and not self.task.done()

    def start(self):
        if not self.running:
            self.task = asyncio.run_coroutine_threadsafe(self._scan_loop(), self.loop)

    def stop(self):
        if self.running:
            self.task.cancel()

    def _on_bpm(self, _, data):
        try:
            r = parse_bpm(bytes(data))
        except Exception as e:
            self.on_status('แปลงข้อมูลไม่ได้: %s %s' % (e, bytes(data).hex())); return
        saved = db_save(r)
        self.on_reading(r, saved)
        if saved:
            sheets_sync.sync_async(DB_PATH)   # no-op ถ้าไม่ได้ตั้งค่า Google Sheets

    async def _scan_loop(self):
        try:
            while True:
                self.on_status('กำลังสแกนหาเครื่อง Omron... กด START/STOP ที่เครื่องเพื่อวัด')
                dev = await BleakScanner.find_device_by_filter(is_omron, timeout=30)
                if not dev:
                    continue
                self.on_status('พบเครื่อง: %s (%s) กำลังเชื่อมต่อ...' % (dev.name, dev.address))
                done = asyncio.Event()
                try:
                    async with BleakClient(dev, disconnected_callback=lambda c: done.set()) as client:
                        try:
                            await client.pair()
                        except Exception:
                            pass
                        await client.start_notify(BPM, self._on_bpm)
                        self.on_status('เชื่อมต่อแล้ว รอค่า...')
                        try:
                            await asyncio.wait_for(done.wait(), timeout=60)
                        except asyncio.TimeoutError:
                            pass
                except asyncio.CancelledError:
                    raise
                except Exception as e:
                    self.on_status('เชื่อมต่อไม่สำเร็จ: %s' % e)
                    await asyncio.sleep(2)
                await asyncio.sleep(1)
        except asyncio.CancelledError:
            self.on_status('หยุดสแกนแล้ว')
            raise

# ---------------- กราฟ ----------------
LEVELS = (('ต่ำ', '#3498db'), ('ปกติ', '#2ecc71'), ('ค่อนข้างสูง', '#f39c12'), ('สูง', '#e74c3c'))
PULSE_COLOR = '#95a5a6'

def bp_level(s, d):
    s = s or 0; d = d or 0
    if s >= 140 or d >= 90: return 3
    if s >= 120 or d >= 80: return 2
    if (s and s < 90) or (d and d < 60): return 0
    return 1

DAY_GAP = 1.0        # ช่องว่างระหว่างวัน = ความกว้าง 1 กลุ่มแท่ง
CLUSTER = 1.0        # ความกว้างกลุ่มแท่ง (SY DI HR) ของการวัด 1 ครั้ง

def day_key(s):
    dt = ts_parse(s)
    return dt.strftime('%Y-%m-%d') if dt else (s or '')[:10]

def compute_bar_positions(days):
    """days: list ของจำนวนการวัดในแต่ละวัน (เรียงตามเวลา) เช่น [2, 1, 3]
    คืน (centers, blocks) โดย centers = ตำแหน่ง x กลางกลุ่มแท่งของแต่ละการวัด
    blocks = [(x_start, x_end)] ขอบของแต่ละวัน การวัดในวันเดียวกันติดกัน ระหว่างวันเว้น DAY_GAP"""
    centers, blocks, x = [], [], 0.0
    for k, n in enumerate(days):
        if k: x += DAY_GAP
        start = x
        for _ in range(n):
            centers.append(x + CLUSTER / 2); x += CLUSTER
        blocks.append((start, x))
    return centers, blocks

DAY_WIDTH = 10.0     # ความกว้างของ 1 วันบนแกน x (เท่ากันทุกวัน) — วันหนึ่งวัดได้ราว 10 ครั้ง
DAY_PAD = 0.6        # ระยะเว้นซ้ายในแต่ละวัน ให้ป้ายเวลาของครั้งแรกไม่ชนเส้นแบ่งวัน

def compute_day_positions(days, width=DAY_WIDTH, pad=DAY_PAD):
    """แกน x ตามลำดับการวัดในวัน ไม่ใช่ตามเวลา: ทุกวันกว้างเท่ากัน (width) ระหว่างวันเว้น DAY_GAP
    วันที่วัด n ครั้ง: step = (width - pad) / n และครั้งที่ i อยู่ที่ x0 + pad + i*step
    (เหลือที่ว่าง 1 step หลังครั้งสุดท้าย) คืน (centers, blocks, steps)
    steps = ระยะห่างระหว่างครั้งของแต่ละวัน ใช้กำหนดความกว้างแท่ง"""
    centers, blocks, steps, x = [], [], [], 0.0
    for k, n in enumerate(days):
        if k: x += DAY_GAP
        step = (width - pad) / max(1, n)
        centers.extend(x + pad + i * step for i in range(n))
        blocks.append((x, x + width)); steps.append(step)
        x += width
    return centers, blocks, steps

def time_label(s):
    """ป้ายเวลา HH:mm ที่แสดงบนจุดแต่ละครั้ง (แทนป้ายเวลาบนแกน)"""
    dt = ts_parse(s)
    return dt.strftime('%H:%M') if dt else ''

def group_days(rows):
    groups = []
    for r in rows:
        k = day_key(r[0] or r[1])
        if groups and groups[-1][0] == k: groups[-1][1].append(r)
        else: groups.append((k, [r]))
    return groups

def draw_chart(ax, rows):
    from matplotlib.patches import Patch
    ax.clear()
    if not rows:
        ax.text(0.5, 0.5, 'ยังไม่มีข้อมูล', ha='center', va='center', transform=ax.transAxes)
    groups = group_days(rows)
    centers, blocks, steps = compute_day_positions([len(g) for _, g in groups])
    flat = [r for _, g in groups for r in g]
    flat_steps = [st for (_, g), st in zip(groups, steps) for _ in g]
    for k, ((day, g), (x0, x1)) in enumerate(zip(groups, blocks)):
        if k % 2 == 0:
            ax.axvspan(x0, x1, color='#000000', alpha=0.04, lw=0)   # แถบพื้นหลังวันเว้นวัน
        dt = ts_parse(g[0][0] or g[0][1])
        ax.text((x0 + x1) / 2, -0.16, dt.strftime('%d/%m/%y') if dt else day, ha='center', va='top',
                fontsize=8, fontweight='bold', transform=ax.get_xaxis_transform())
    for xc, step, (m, rc, s, d, pl, st) in zip(centers, flat_steps, flat):
        col = LEVELS[bp_level(s, d)][1]
        bw = min(0.27, step * 0.9 / 3)
        for j, (v, c, a, lab) in enumerate(((s, col, 1.0, 'SY'), (d, col, 0.55, 'DI'),
                                             (pl, PULSE_COLOR, 1.0, 'HR'))):
            if v is None: continue
            x = xc + (j - 1) * bw
            ax.bar(x, v, bw * 0.95, color=c, alpha=a)
            ax.text(x, v + 2, '%g' % round(v), ha='center', va='bottom', fontsize=8, fontweight='bold')
            ax.text(x, -4, lab, ha='center', va='top', fontsize=7, color='#444')
        top = max([v for v in (s, d, pl) if v is not None] or [0])
        ax.text(xc, top + 12, time_label(m or rc), ha='center', va='bottom', fontsize=8, color='#333')   # เวลาบนจุด
    ax.axhline(120, color='#e67e22', ls='--', lw=0.8)
    ax.axhline(80, color='#3498db', ls='--', lw=0.8)
    ax.set_xticks([])   # ไม่มีป้ายเวลาบนแกน x: เวลาอยู่บนแต่ละครั้ง วันที่อยู่ใต้แต่ละวัน
    if blocks: ax.set_xlim(blocks[0][0] - 0.2, blocks[-1][1] + 0.2)
    ax.set_ylim(0, 225)
    ax.set_ylabel('mmHg / ครั้งต่อนาที')
    ax.set_title('ความดันโลหิต Omron HEM-7600T')
    handles = [Patch(color=c, label=t) for t, c in LEVELS] + [Patch(color=PULSE_COLOR, label='ชีพจร (HR)')]
    ax.legend(handles=handles, loc='upper left', fontsize=8, ncol=5,
              title='ต่ำ <90/60  ปกติ <120/80  ค่อนข้างสูง 120-139/80-89  สูง ≥140/90\n'
                    'SY=ตัวบน  DI=ตัวล่าง(จาง)  HR=ชีพจร', title_fontsize=7)

# ---------------- หน้าจอ tkinter ----------------
class App:
    def __init__(self, root):
        self.root = root
        root.title('Omron BP — HEM-7600T')
        self.icon_img = self.bulb_img = self.btn_img = None
        try:
            if os.name == 'nt' and os.path.exists(ICON_ICO):
                root.iconbitmap(default=ICON_ICO)
            elif os.path.exists(ICON_PNG):
                self.icon_img = tk.PhotoImage(file=ICON_PNG); root.iconphoto(True, self.icon_img)
        except tk.TclError:
            pass
        root.geometry('900x620')
        root.minsize(700, 500)
        style = ttk.Style(root)
        if 'vista' in style.theme_names():
            style.theme_use('vista')
        try:
            import tkinter.font as tkfont
            for f in ('TkDefaultFont', 'TkTextFont', 'TkHeadingFont'):
                tkfont.nametofont(f).configure(family='Segoe UI')
        except Exception:
            pass
        style.configure('Title.TLabel', font=('Segoe UI', 16, 'bold'))
        style.configure('Reading.TLabel', font=('Segoe UI', 32, 'bold'))

        top = ttk.Frame(root, padding=10); top.pack(fill='x')
        ttk.Label(top, text='ความดันโลหิต Omron HEM-7600T', style='Title.TLabel').pack(anchor='w')
        self.status = ttk.Label(top, text='พร้อม กด Scan เพื่อเริ่ม'); self.status.pack(anchor='w', pady=(4, 0))
        try:
            self.bulb_img = tk.PhotoImage(file=BULB_PNG) if os.path.exists(BULB_PNG) else None
        except tk.TclError:
            self.bulb_img = None
        # ลูกบีบสีแดงเล็ก ๆ หน้าตัวเลขความดัน
        self.reading = ttk.Label(top, text='---/--- mmHg   HR --', style='Reading.TLabel',
                                 **({'image': self.bulb_img, 'compound': 'left'} if self.bulb_img else {}))
        self.reading.pack(anchor='w', pady=6)
        self.detail = ttk.Label(top, text=''); self.detail.pack(anchor='w')

        bar = ttk.Frame(root, padding=(10, 0)); bar.pack(fill='x')
        self.scan_btn = ttk.Button(bar, text='Scan', command=self.toggle_scan); self.scan_btn.pack(side='left')
        try:   # ปุ่มซ่อน/แสดงกราฟเป็นไอคอนแอป
            if os.path.exists(ICON_PNG):
                self.btn_img = tk.PhotoImage(file=ICON_PNG).subsample(8, 8)
        except tk.TclError:
            self.btn_img = None
        self.view_btn = ttk.Button(bar, text='Graph', command=self.toggle_view,
                                   **({'image': self.btn_img, 'compound': 'left'} if self.btn_img else {}))
        self.view_btn.pack(side='left', padx=6)
        ttk.Button(bar, text='Report', command=self.open_report).pack(side='left')

        self.body = ttk.Frame(root, padding=10); self.body.pack(fill='both', expand=True)
        cols = ('time', 'sys', 'dia', 'hr', 'level', 'warn')
        self.tree = ttk.Treeview(self.body, columns=cols, show='headings', height=10)
        for c, t, w in zip(cols, ('เวลา', 'SY', 'DI', 'HR', 'ระดับ', 'คำเตือน'), (160, 60, 60, 60, 110, 220)):
            self.tree.heading(c, text=t); self.tree.column(c, width=w, anchor='center')
        for i, (t, c) in enumerate(LEVELS):
            self.tree.tag_configure(str(i), foreground=c)
        self.tree.tag_configure('sep', background='#f0f0f0')
        self.chart_frame = ttk.Frame(self.body)
        self.canvas = None
        self.showing_graph = False
        self.tree.pack(fill='both', expand=True)
        want_graph = bool(load_ui_state().get('graph_visible', False))   # จำสถานะซ่อน/แสดงกราฟ

        self.ble = BLEWorker(lambda m: root.after(0, self.set_status, m),
                             lambda r, s: root.after(0, self.got_reading, r, s))
        root.protocol('WM_DELETE_WINDOW', self.quit)
        if want_graph:
            self.toggle_view()
        else:
            self.refresh()

    def set_status(self, msg):
        self.status.config(text=msg)
        self.scan_btn.config(text='Stop' if self.ble.running else 'Scan')

    def got_reading(self, r, saved):
        n = lambda v: '-' if v is None else '%g' % round(v)
        self.reading.config(text='%s/%s mmHg   HR %s' % (n(r['systolic']), n(r['diastolic']), n(r['pulse'])),
                            foreground=LEVELS[bp_level(r['systolic'], r['diastolic'])][1])
        self.detail.config(text=fmt(r) + ('  (บันทึกแล้ว)' if saved else '  (มีในฐานข้อมูลแล้ว)'))
        self.refresh()

    def toggle_scan(self):
        if self.ble.running:
            self.ble.stop(); self.scan_btn.config(text='Scan')
        else:
            self.ble.start(); self.scan_btn.config(text='Stop')

    def toggle_view(self):
        self.showing_graph = not self.showing_graph
        if self.showing_graph:
            self.tree.pack_forget(); self.chart_frame.pack(fill='both', expand=True)
            self.view_btn.config(text='Data')
        else:
            self.chart_frame.pack_forget(); self.tree.pack(fill='both', expand=True)
            self.view_btn.config(text='Graph')
        save_ui_state({**load_ui_state(), 'graph_visible': self.showing_graph})
        self.refresh()

    def refresh(self):
        rows = recent(10)
        self.tree.delete(*self.tree.get_children())
        g = lambda v: '-' if v is None else '%g' % v
        prev = None
        for m, rc, s, d, pl, st in rows:
            if prev is not None and day_key(m or rc) != prev:
                self.tree.insert('', 'end', values=('',) * 6, tags=('sep',))   # แถวว่างคั่นวัน
            prev = day_key(m or rc)
            lv = bp_level(s, d)
            w = ', '.join(t for b, t in WARN if (st or 0) & b)
            self.tree.insert('', 'end', values=(ts_display(m or rc), g(s), g(d), g(pl), LEVELS[lv][0], w), tags=(str(lv),))
        if self.showing_graph:
            self.draw_graph(list(reversed(rows)))

    def draw_graph(self, rows):
        if self.canvas is None:
            import matplotlib
            matplotlib.use('TkAgg')
            from matplotlib.figure import Figure
            from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg
            matplotlib.rcParams['font.family'] = ['Tahoma', 'Leelawadee UI', 'DejaVu Sans']
            self.fig = Figure(figsize=(8, 4.5), dpi=100)
            self.ax = self.fig.add_subplot(111)
            self.canvas = FigureCanvasTkAgg(self.fig, master=self.chart_frame)
            self.canvas.get_tk_widget().pack(fill='both', expand=True)
        draw_chart(self.ax, rows)
        self.fig.tight_layout()
        self.canvas.draw_idle()

    def open_report(self):
        import report_viewer
        rows = list(reversed(recent(1000)))
        out = os.path.join(os.path.dirname(DB_PATH), 'report')
        _, pngs = report_viewer.generate_report(rows, out, draw_chart)
        report_viewer.ReportViewer(self.root, pngs)

    def quit(self):
        self.ble.stop()
        self.root.after(200, self.root.destroy)

def enable_dpi_awareness():
    if sys.platform == 'win32':
        try:
            import ctypes
            ctypes.windll.shcore.SetProcessDpiAwareness(2)
        except Exception:
            try: ctypes.windll.user32.SetProcessDPIAware()
            except Exception: pass

def main():
    db_init()
    enable_dpi_awareness()
    root = tk.Tk()
    App(root)
    root.mainloop()

if __name__ == '__main__':
    main()
