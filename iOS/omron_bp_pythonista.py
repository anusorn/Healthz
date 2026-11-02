# Omron HEM-7600T BLE reader สำหรับ Pythonista (iOS) ใช้โมดูล cb ของ Pythonista
# NATIVE UI REQUIREMENT: ใช้เฉพาะโมดูล ui ของ Pythonista (UIKit จริง) ฟอนต์ <system> รองรับ Dark Mode ของระบบเท่าที่ ui ทำได้
# หมายเหตุ:
# - ครั้งแรก iOS จะถามสิทธิ์บลูทูธ ให้กดอนุญาต
# - จับคู่: ปิดเครื่อง แล้วกดปุ่ม Connection ค้างจน P กะพริบ จากนั้นรันสคริปต์นี้ iOS จะขึ้นหน้าต่างให้จับคู่
# - ถ้าเครื่องเคยจับคู่กับแอปอื่นหรือ iPhone ไว้แล้ว อาจต้องลบออกใน การตั้งค่า > บลูทูธ ก่อน
# - เครื่องเชื่อมต่อแค่ช่วงสั้นๆ ตอนส่งค่า สคริปต์จะสแกนใหม่เองหลังตัดการเชื่อมต่อ
# - ไม่เขียนเวลาลงเครื่อง (cb ของ Pythonista เขียนค่าไม่ได้ ขึ้น PY_SSIZE_T_CLEAN error) เครื่องตั้งเวลาเองตอนจับคู่
# - เก็บค่าลง SQLite ไฟล์ bp_readings.db ในโฟลเดอร์ Documents ของ Pythonista (sqlite3 มีใน Pythonista อยู่แล้ว)
# - หน้าจอแอปทำด้วยโมดูล ui ของ Pythonista ปิดหน้าต่างเพื่อหยุดโปรแกรม

import cb, ui, struct, time, sqlite3, os, json, threading
from objc_util import on_main_thread
from datetime import datetime

NAME_KEYS = ('7600', 'EVOLV', 'BLESMART', 'OMRON', 'BP7000')
BPS, BPM, BPF = '1810', '2A35', '2A49'
CTS, CTS_TIME = '1805', '2A2B'

def sfloat(raw):
    m = raw & 0x0FFF
    e = raw >> 12
    if m in (0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801):
        return float('nan')
    if m >= 0x0800: m -= 0x1000
    if e >= 0x8: e -= 0x10
    return m * (10 ** e)

def parse_bpm(data):
    f = data[0]; i = 1
    s, d, mp = struct.unpack_from('<HHH', data, i); i += 6
    r = {'unit': 'kPa' if f & 1 else 'mmHg',
         'systolic': sfloat(s), 'diastolic': sfloat(d), 'map': sfloat(mp)}
    if f & 0x02:
        y, mo, dd, h, mi, se = struct.unpack_from('<HBBBBB', data, i); i += 7
        try: r['timestamp'] = datetime(y, mo, dd, h, mi, se)
        except ValueError: r['timestamp'] = None
    if f & 0x04:
        r['pulse'] = sfloat(struct.unpack_from('<H', data, i)[0]); i += 2
    if f & 0x08:
        r['user_id'] = data[i]; i += 1
    if f & 0x10:
        st = struct.unpack_from('<H', data, i)[0]; i += 2
        r['status'] = {'body_movement': bool(st & 1), 'cuff_loose': bool(st & 2),
                       'irregular_pulse': bool(st & 4),
                       'pulse_range': (st >> 3) & 3,
                       'bad_position': bool(st & 0x20)}
    return r

def to_mmhg(v, unit):
    return v * 7.50062 if unit == 'kPa' else v

def fmt(r):
    n = lambda v: '-' if v != v else '%g' % round(to_mmhg(v, r['unit']))
    out = 'ความดัน %s/%s mmHg' % (n(r['systolic']), n(r['diastolic']))
    if 'pulse' in r: out += '  ชีพจร %s' % ('-' if r['pulse'] != r['pulse'] else '%g' % r['pulse'])
    if r.get('timestamp'): out += '  เวลา %s' % r['timestamp'].strftime('%d/%m/%Y %H:%M')
    st = r.get('status')
    if st:
        w = []
        if st['body_movement']: w.append('ขยับตัว')
        if st['cuff_loose']: w.append('ผ้าพันแขนหลวม')
        if st['irregular_pulse']: w.append('ชีพจรผิดจังหวะ')
        if st['bad_position']: w.append('ตำแหน่งวัดไม่ถูก')
        if w: out += '  ⚠ ' + ', '.join(w)
    return out

# ---------------- วันที่/เวลา ----------------
# เก็บเป็น ISO 8601 พร้อม offset เช่น 2026-11-02T22:51:00+07:00 แถวเก่า 'YYYY-MM-DD HH:MM:SS' ยังอ่านได้
def ts_store(dt):
    return dt.astimezone().isoformat(timespec='seconds') if dt else None

def ts_parse(s):
    if not s: return None
    try: dt = datetime.fromisoformat(s)
    except ValueError: return None
    return dt if dt.tzinfo else dt.astimezone()

def ts_display(s):
    dt = ts_parse(s)
    return dt.strftime('%d/%m/%Y %H:%M') if dt else (s or '')

def ts_chart(s):
    dt = ts_parse(s)
    return dt.strftime('%d/%m/%y\n%H:%M') if dt else (s or '')

def day_key(s):
    dt = ts_parse(s)
    return dt.strftime('%Y-%m-%d') if dt else (s or '')[:10]

# ---------------- จัดกลุ่มตามวัน (ใช้ทั้งกราฟและรายการ) ----------------
DAY_GAP = 1.0    # ช่องว่างระหว่างวัน = 1 กลุ่มแท่ง
CLUSTER = 1.0

def compute_bar_positions(days):
    centers, blocks, x = [], [], 0.0
    for k, n in enumerate(days):
        if k: x += DAY_GAP
        start = x
        for _ in range(n):
            centers.append(x + CLUSTER / 2); x += CLUSTER
        blocks.append((start, x))
    return centers, blocks

def group_days(rows):
    groups = []
    for r in rows:
        k = day_key(r[0] or r[1])
        if groups and groups[-1][0] == k: groups[-1][1].append(r)
        else: groups.append((k, [r]))
    return groups

def table_items(rows):
    """รายการแบบแบ่งวัน: หัววัน + แถวการวัด + แถวว่างคั่นระหว่างวัน"""
    g = lambda v: '-' if v is None else '%g' % v
    items = []
    for k, (day, rs) in enumerate(group_days(rows)):
        if k: items.append('')
        dt = ts_parse(rs[0][0] or rs[0][1])
        items.append('📅 ' + (dt.strftime('%d/%m/%Y') if dt else day))
        for m, rc, s, d, pl, st in rs:
            items.append('   %s   %s/%s   ชีพจร %s%s' % (ts_display(m or rc), g(s), g(d), g(pl), '  ⚠' if st else ''))
    return items

# ---------------- ซูม (ใช้ในหน้ารายงาน) ----------------
class ZoomState(object):
    MIN, MAX, STEP = 0.25, 4.0, 1.25
    def __init__(self, zoom=1.0): self.zoom = self.clamp(zoom)
    @classmethod
    def clamp(cls, z): return max(cls.MIN, min(cls.MAX, z))
    def zoom_in(self): self.zoom = self.clamp(round(self.zoom * self.STEP, 6)); return self.zoom
    def zoom_out(self): self.zoom = self.clamp(round(self.zoom / self.STEP, 6)); return self.zoom
    def reset(self): self.zoom = 1.0; return self.zoom
    def fit_width(self, cw, vw, margin=0):
        if cw > 0: self.zoom = self.clamp((vw - 2 * margin) / cw)
        return self.zoom

# ---------------- Google Sheets (ไม่บังคับ) ----------------
# ใส่ URL ของ Apps Script web app ที่ผูกกับชีตชื่อ SHEET_NAME และ token ลับ ถ้าเว้นว่างจะไม่ส่งอะไรเลย
SHEET_NAME = 'Omron HEM-7600T BP Readings'
SHEETS_WEBAPP_URL = ''
SHEETS_TOKEN = ''

def sheets_payload(r):
    st = r.get('status')
    warn = [t for k, t in (('body_movement', 'ขยับตัว'), ('cuff_loose', 'ผ้าพันแขนหลวม'),
                           ('irregular_pulse', 'ชีพจรผิดจังหวะ'), ('bad_position', 'ตำแหน่งวัดไม่ถูก'))
            if st and st.get(k)]
    v = lambda x: None if x is None or x != x else round(to_mmhg(x, r['unit']), 1)
    return {'token': SHEETS_TOKEN, 'measured_at': ts_store(r.get('timestamp')),
            'received_at': ts_store(datetime.now()), 'systolic': v(r['systolic']),
            'diastolic': v(r['diastolic']), 'map': v(r['map']),
            'pulse': None if r.get('pulse') is None or r['pulse'] != r['pulse'] else r['pulse'],
            'unit': 'mmHg', 'user_id': r.get('user_id'), 'status': status_int(st),
            'status_text': ', '.join(warn)}

def sheets_post(r, urlopen=None):
    if not SHEETS_WEBAPP_URL: return False
    def run():
        try:
            import urllib.request
            req = urllib.request.Request(SHEETS_WEBAPP_URL, data=json.dumps(sheets_payload(r)).encode('utf-8'),
                                         headers={'Content-Type': 'application/json'})
            (urlopen or urllib.request.urlopen)(req, timeout=15).read()
        except Exception as e:
            print('Google Sheets ส่งไม่สำเร็จ:', e)
    threading.Thread(target=run, daemon=True).start()
    return True

def status_int(st):
    if not st: return None
    return (st['body_movement'] | st['cuff_loose'] << 1 | st['irregular_pulse'] << 2 |
            st['pulse_range'] << 3 | st['bad_position'] << 5)

_DOC_DIR = os.path.join(os.path.expanduser('~'), 'Documents')
os.makedirs(_DOC_DIR, exist_ok=True)
DB_PATH = os.path.join(_DOC_DIR, 'bp_readings.db')

def db_init():
    con = sqlite3.connect(DB_PATH)
    con.execute("""CREATE TABLE IF NOT EXISTS readings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        measured_at TEXT,
        received_at TEXT NOT NULL,
        systolic REAL, diastolic REAL, map REAL, pulse REAL,
        unit TEXT, user_id INTEGER, status INTEGER,
        UNIQUE(measured_at, systolic, diastolic, pulse))""")
    if 'synced' not in [c[1] for c in con.execute('PRAGMA table_info(readings)')]:
        con.execute('ALTER TABLE readings ADD COLUMN synced INTEGER NOT NULL DEFAULT 0')
    con.commit(); con.close()

def db_save(r):
    nanv = lambda v: None if v is None or v != v else round(to_mmhg(v, r['unit']), 1)
    ts = r.get('timestamp')
    st = r.get('status')
    con = sqlite3.connect(DB_PATH)
    cur = con.execute("""INSERT OR IGNORE INTO readings
        (measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status)
        VALUES (?,?,?,?,?,?,?,?,?)""",
        (ts_store(ts), ts_store(datetime.now()),
         nanv(r['systolic']), nanv(r['diastolic']), nanv(r['map']),
         None if r.get('pulse') is None or r['pulse'] != r['pulse'] else r['pulse'],
         'mmHg', r.get('user_id'),
         status_int(st)))
    con.commit(); saved = cur.rowcount; con.close()
    return saved

def recent(n=10):
    con = sqlite3.connect(DB_PATH)
    rows = con.execute("""SELECT measured_at, received_at, systolic, diastolic, pulse, status
        FROM readings ORDER BY COALESCE(measured_at, received_at) DESC LIMIT ?""", (n,)).fetchall()
    con.close()
    return rows

# ---------------- กราฟแท่ง ----------------
# สีของแท่งตัวบน/ตัวล่าง บอกระดับความดันของการวัดครั้งนั้น
LEVELS = (('ต่ำ', '#3498db'), ('ปกติ', '#2ecc71'), ('ค่อนข้างสูง', '#f39c12'), ('สูง', '#e74c3c'))
PULSE_COLOR = '#95a5a6'

def bp_level(s, d):
    s = s or 0; d = d or 0
    if s >= 140 or d >= 90: return 3
    if s >= 120 or d >= 80: return 2
    if (s and s < 90) or (d and d < 60): return 0
    return 1

class Chart(ui.View):
    def __init__(self, **kw):
        ui.View.__init__(self, **kw)
        self.rows = []
        self.background_color = '#f4f6f8'

    def draw_legend(self, w):
        items = list(LEVELS) + [('ชีพจร', PULSE_COLOR)]
        iw = w / len(items)
        for k, (txt, col) in enumerate(items):
            x = k * iw + 4
            ui.set_color(col)
            ui.Path.rect(x, 5, 10, 10).fill()
            ui.draw_string(txt, (x + 13, 2, iw - 15, 16), font=('<system>', 10), color='#333')
        ui.draw_string('ต่ำ <90/60   ปกติ <120/80   ค่อนข้างสูง 120-139/80-89   สูง ≥140/90',
                       (0, 18, w, 14), font=('<system>', 8), color='#666', alignment=ui.ALIGN_CENTER)
        ui.draw_string('SY=ตัวบน  DI=ตัวล่าง(จาง)  HR=ชีพจร  ตัวเลขบนแท่ง=ค่าที่วัดได้',
                       (0, 30, w, 14), font=('<system>', 8), color='#666', alignment=ui.ALIGN_CENTER)

    def draw(self):
        rows = list(reversed(self.rows))
        w, h = self.width, self.height
        top, bottom, left = 50, 42, 34
        ch = h - top - bottom
        vmax = 200.0
        self.draw_legend(w)
        # เส้นอ้างอิง 120 และ 80
        for ref, col in ((120, '#e67e22'), (80, '#3498db')):
            y = top + ch * (1 - ref / vmax)
            ui.set_color(col)
            p = ui.Path(); p.move_to(left, y); p.line_to(w - 8, y)
            p.line_width = 0.5; p.set_line_dash([4, 4]); p.stroke()
            ui.draw_string(str(ref), (2, y - 7, 30, 14), font=('<system>', 10), color=col)
        if not rows:
            ui.draw_string('ยังไม่มีข้อมูล', (0, h / 2 - 10, w, 20),
                           font=('<system>', 14), color='#888', alignment=ui.ALIGN_CENTER)
            return
        groups = group_days(rows)
        centers, blocks = compute_bar_positions([len(g) for _, g in groups])
        flat = [r for _, g in groups for r in g]
        slot = (w - left - 8) / max(blocks[-1][1], 1)
        bw = max(3, slot / 4)
        X = lambda u: left + u * slot
        for k, ((day, g), (x0, x1)) in enumerate(zip(groups, blocks)):
            if k % 2 == 0:   # แถบพื้นหลังวันเว้นวัน
                ui.set_color((0, 0, 0, 0.04)); ui.Path.rect(X(x0), top, (x1 - x0) * slot, ch).fill()
            dt = ts_parse(g[0][0] or g[0][1])
            ui.draw_string(dt.strftime('%d/%m/%y') if dt else day, (X(x0), h - 14, (x1 - x0) * slot, 12),
                           font=('<system-bold>', 8), color='#333', alignment=ui.ALIGN_CENTER)
        for xc, (m, rc, s, d, pl, st) in zip(centers, flat):
            x = X(xc) - bw * 1.5
            col = LEVELS[bp_level(s, d)][1]
            for j, (v, c, alpha) in enumerate(((s, col, 1.0), (d, col, 0.55), (pl, PULSE_COLOR, 1.0))):
                if v is None: continue
                bh = ch * min(v, vmax) / vmax
                ui.set_color(c)
                path = ui.Path.rect(x + j * bw, top + ch - bh, bw - 1, bh)
                if alpha < 1:
                    path.fill(); ui.set_color((1, 1, 1, 0.45)); path.fill()
                else:
                    path.fill()
                bx = x + j * bw - 6
                # ตัวเลขบนหัวแท่ง
                ui.draw_string('%g' % round(v), (bx, top + ch - bh - 11, bw + 12, 10),
                               font=('<system-bold>', 7), color='#222', alignment=ui.ALIGN_CENTER)
                # ตัวย่อใต้แท่ง
                ui.draw_string(('SY', 'DI', 'HR')[j], (bx - 2, top + ch + 1, bw + 16, 10),
                               font=('<system>', 6), color='#444', alignment=ui.ALIGN_CENTER)
            # เวลา (วันที่อยู่ใต้กลุ่มวัน)
            ui.draw_string(ts_chart(m or rc), (X(xc) - slot / 2, h - bottom + 11, slot, 20),
                           font=('<system>', 7), color='#555', alignment=ui.ALIGN_CENTER)

class ReportViewer(ui.View):
    """ดูกราฟแบบขยายได้: ScrollView + ImageView ปุ่ม − / + / 100% / Fit"""
    def __init__(self, rows):
        self.name = 'รายงาน'
        self.background_color = 'white'
        self.zoom = ZoomState()
        self.base = (1100, 600)
        with ui.ImageContext(*self.base) as ctx:
            c = Chart(frame=(0, 0) + self.base); c.rows = rows; c.draw()
            self.img = ctx.get_image()
        self.sv = ui.ScrollView(); self.iv = ui.ImageView(image=self.img)
        self.sv.add_subview(self.iv); self.add_subview(self.sv)
        self.btns = []
        for t, f in (('−', self.zoom.zoom_out), ('+', self.zoom.zoom_in), ('100%', self.zoom.reset), ('Fit', self.fit)):
            b = ui.Button(title=t, font=('<system-bold>', 16)); b.action = lambda s, f=f: (f(), self.apply())
            self.btns.append(b); self.add_subview(b)
        self.lbl = ui.Label(alignment=ui.ALIGN_RIGHT); self.add_subview(self.lbl)

    def fit(self): self.zoom.fit_width(self.base[0], self.width, 4)

    def layout(self):
        for i, b in enumerate(self.btns): b.frame = (8 + i * 64, 6, 60, 32)
        self.lbl.frame = (self.width - 90, 6, 80, 32)
        self.sv.frame = (0, 44, self.width, self.height - 44)
        self.apply()

    def apply(self):
        w, h = self.base[0] * self.zoom.zoom, self.base[1] * self.zoom.zoom
        self.iv.frame = (0, 0, w, h); self.sv.content_size = (w, h)
        self.lbl.text = '%d%%' % round(self.zoom.zoom * 100)

# ---------------- หน้าจอหลัก ----------------
class App(ui.View):
    def __init__(self):
        self.name = 'ความดัน Omron'
        self.background_color = 'white'
        self.title = ui.Label(text='HEM-7600T', font=('<system-bold>', 22),
                              alignment=ui.ALIGN_CENTER)
        self.status = ui.Label(text='กด Scan เพื่อเริ่ม', font=('<system>', 13),
                               text_color='#666', alignment=ui.ALIGN_CENTER, number_of_lines=2)
        self.big = ui.Label(text='---/---', font=('<system-bold>', 54),
                            alignment=ui.ALIGN_CENTER)
        self.sub = ui.Label(text='mmHg   ชีพจร --', font=('<system>', 16),
                            text_color='#444', alignment=ui.ALIGN_CENTER, number_of_lines=2)
        self.scan_btn = self.mk_btn('Scan', '#2c7be5', self.on_scan)
        self.data_btn = self.mk_btn('Data', '#00a36c', self.on_data)
        self.report_btn = self.mk_btn('Zoom', '#6c757d', self.on_report)
        self.chart = Chart()
        self.table = ui.TableView(row_height=34)
        self.table.hidden = True
        for v in (self.title, self.status, self.big, self.sub, self.scan_btn,
                  self.data_btn, self.report_btn, self.chart, self.table):
            self.add_subview(v)
        self.scanning = False
        self.show_chart = True
        self.refresh_data()

    def mk_btn(self, title, color, action):
        b = ui.Button(title=title, background_color=color, tint_color='white',
                      font=('<system-bold>', 18), corner_radius=10)
        b.action = action
        return b

    def layout(self):
        w, h = self.width, self.height
        self.title.frame = (0, 10, w, 30)
        self.status.frame = (10, 42, w - 20, 36)
        self.big.frame = (0, 80, w, 64)
        self.sub.frame = (0, 144, w, 40)
        bw = (w - 64) / 3
        self.scan_btn.frame = (16, 192, bw, 46)
        self.data_btn.frame = (32 + bw, 192, bw, 46)
        self.report_btn.frame = (48 + 2 * bw, 192, bw, 46)
        self.chart.frame = (10, 250, w - 20, h - 260)
        self.table.frame = self.chart.frame

    # ปุ่ม Scan: เริ่ม/หยุดสแกน
    def on_scan(self, sender):
        if not self.scanning:
            self.scanning = True
            sender.title = 'Stop'
            self.set_status('กำลังสแกนหาเครื่อง Omron...')
            delegate.p = None
            cb.scan_for_peripherals()
        else:
            self.scanning = False
            sender.title = 'Scan'
            cb.reset()
            cb.set_central_delegate(delegate)
            self.set_status('หยุดสแกนแล้ว')

    # ปุ่ม Data: สลับกราฟ / รายการ
    def on_data(self, sender):
        self.show_chart = not self.show_chart
        self.chart.hidden = not self.show_chart
        self.table.hidden = self.show_chart
        sender.title = 'Data' if self.show_chart else 'Graph'
        self.refresh_data()

    def refresh_data(self):
        rows = recent(10)
        self.chart.rows = rows
        self.chart.set_needs_display()
        items = table_items(rows)
        self.table.data_source = ui.ListDataSource(items or ['ยังไม่มีข้อมูล'])
        self.table.reload()

    def on_report(self, sender):
        ReportViewer(list(reversed(recent(30)))).present('fullscreen')

    @on_main_thread
    def set_status(self, text):
        self.status.text = text

    @on_main_thread
    def show_reading(self, r):
        n = lambda v: '-' if v is None or v != v else '%g' % round(to_mmhg(v, r['unit']))
        self.big.text = '%s/%s' % (n(r['systolic']), n(r['diastolic']))
        sub = 'mmHg   ชีพจร %s' % n(r.get('pulse'))
        st = r.get('status')
        if st:
            w = [t for k, t in (('body_movement', 'ขยับตัว'), ('cuff_loose', 'ผ้าพันแขนหลวม'),
                               ('irregular_pulse', 'ชีพจรผิดจังหวะ'), ('bad_position', 'ตำแหน่งวัดไม่ถูก'))
                 if st.get(k)]
            if w: sub += '\n⚠ ' + ', '.join(w)
        self.sub.text = sub
        self.refresh_data()

    def will_close(self):
        cb.reset()

# ---------------- BLE ----------------
class OmronDelegate(object):
    def __init__(self):
        self.p = None

    def did_discover_peripheral(self, p):
        name = (p.name or '').upper()
        if self.p is None and any(k in name for k in NAME_KEYS):
            app.set_status('พบเครื่อง: %s กำลังเชื่อมต่อ...' % p.name)
            self.p = p
            cb.stop_scan()
            cb.connect_peripheral(p)

    def did_connect_peripheral(self, p):
        app.set_status('เชื่อมต่อแล้ว')
        p.discover_services()

    def did_fail_to_connect_peripheral(self, p, error):
        app.set_status('เชื่อมต่อไม่สำเร็จ: %s' % error)
        self.rescan()

    def did_disconnect_peripheral(self, p, error):
        app.set_status('ตัดการเชื่อมต่อ กำลังรอเครื่องส่งค่าครั้งถัดไป...')
        self.rescan()

    def did_discover_services(self, p, error):
        for s in p.services:
            if s.uuid.upper() == BPS:
                p.discover_characteristics(s)

    def did_discover_characteristics(self, s, error):
        p = self.p
        for c in s.characteristics:
            u = c.uuid.upper()
            if u == BPM:
                p.set_notify_value(c, True)
                app.set_status('รอค่า: กด START/STOP เพื่อวัด\nหรือกดปุ่ม Connection เพื่อส่งค่าที่ค้าง')
            elif u == BPF:
                p.read_characteristic_value(c)

    def did_update_value(self, c, error):
        if error or c.value is None:
            return
        if c.uuid.upper() == BPM:
            try:
                r = parse_bpm(bytes(c.value))
                saved = db_save(r)
                if saved: sheets_post(r)   # ไม่ทำอะไรถ้าไม่ได้ตั้ง SHEETS_WEBAPP_URL
                app.show_reading(r)
                app.set_status('ได้ค่าใหม่ บันทึกแล้ว' if saved else 'ค่านี้มีในฐานข้อมูลแล้ว')
            except Exception as e:
                app.set_status('แปลงข้อมูลไม่ได้: %s' % e)

    def rescan(self):
        self.p = None
        if app.scanning:
            time.sleep(1)
            cb.scan_for_peripherals()

db_init()
delegate = OmronDelegate()
cb.set_central_delegate(delegate)
app = App()
app.present('fullscreen')
