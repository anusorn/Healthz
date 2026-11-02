# Omron HEM-7600T BLE reader สำหรับ Pythonista (iOS) ใช้โมดูล cb ของ Pythonista
# หมายเหตุ:
# - ครั้งแรก iOS จะถามสิทธิ์บลูทูธ ให้กดอนุญาต
# - จับคู่: ปิดเครื่อง แล้วกดปุ่ม Connection ค้างจน P กะพริบ จากนั้นรันสคริปต์นี้ iOS จะขึ้นหน้าต่างให้จับคู่
# - ถ้าเครื่องเคยจับคู่กับแอปอื่นหรือ iPhone ไว้แล้ว อาจต้องลบออกใน การตั้งค่า > บลูทูธ ก่อน
# - เครื่องเชื่อมต่อแค่ช่วงสั้นๆ ตอนส่งค่า สคริปต์จะสแกนใหม่เองหลังตัดการเชื่อมต่อ
# - ไม่เขียนเวลาลงเครื่อง (cb ของ Pythonista เขียนค่าไม่ได้ ขึ้น PY_SSIZE_T_CLEAN error) เครื่องตั้งเวลาเองตอนจับคู่
# - เก็บค่าลง SQLite ไฟล์ bp_readings.db ในโฟลเดอร์ Documents ของ Pythonista (sqlite3 มีใน Pythonista อยู่แล้ว)
# - หน้าจอแอปทำด้วยโมดูล ui ของ Pythonista ปิดหน้าต่างเพื่อหยุดโปรแกรม

import cb, ui, struct, time, sqlite3, os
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
    if r.get('timestamp'): out += '  เวลา %s' % r['timestamp'].strftime('%Y-%m-%d %H:%M')
    st = r.get('status')
    if st:
        w = []
        if st['body_movement']: w.append('ขยับตัว')
        if st['cuff_loose']: w.append('ผ้าพันแขนหลวม')
        if st['irregular_pulse']: w.append('ชีพจรผิดจังหวะ')
        if st['bad_position']: w.append('ตำแหน่งวัดไม่ถูก')
        if w: out += '  ⚠ ' + ', '.join(w)
    return out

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
    con.commit(); con.close()

def db_save(r):
    nanv = lambda v: None if v is None or v != v else round(to_mmhg(v, r['unit']), 1)
    ts = r.get('timestamp')
    st = r.get('status')
    con = sqlite3.connect(DB_PATH)
    cur = con.execute("""INSERT OR IGNORE INTO readings
        (measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status)
        VALUES (?,?,?,?,?,?,?,?,?)""",
        (ts.strftime('%Y-%m-%d %H:%M:%S') if ts else None,
         datetime.now().strftime('%Y-%m-%d %H:%M:%S'),
         nanv(r['systolic']), nanv(r['diastolic']), nanv(r['map']),
         None if r.get('pulse') is None or r['pulse'] != r['pulse'] else r['pulse'],
         'mmHg', r.get('user_id'),
         None if not st else (st['body_movement'] | st['cuff_loose'] << 1 |
                              st['irregular_pulse'] << 2 | st['pulse_range'] << 3 |
                              st['bad_position'] << 5)))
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
        slot = (w - left - 8) / len(rows)
        bw = max(3, slot / 4)
        for i, (m, rc, s, d, pl, st) in enumerate(rows):
            x = left + i * slot + slot / 2 - bw * 1.5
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
            label = (m or rc or '')[5:16].replace(' ', '\n')
            ui.draw_string(label, (left + i * slot, h - bottom + 13, slot, 28),
                           font=('<system>', 8), color='#555', alignment=ui.ALIGN_CENTER)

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
        self.chart = Chart()
        self.table = ui.TableView(row_height=34)
        self.table.hidden = True
        for v in (self.title, self.status, self.big, self.sub, self.scan_btn,
                  self.data_btn, self.chart, self.table):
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
        bw = (w - 48) / 2
        self.scan_btn.frame = (16, 192, bw, 46)
        self.data_btn.frame = (32 + bw, 192, bw, 46)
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
        items = []
        for m, rc, s, d, pl, st in rows:
            items.append('%s   %s/%s   ชีพจร %s%s' % (
                (m or rc)[5:16], '%g' % s if s is not None else '-',
                '%g' % d if d is not None else '-', '%g' % pl if pl is not None else '-',
                '  ⚠' if st else ''))
        self.table.data_source = ui.ListDataSource(items or ['ยังไม่มีข้อมูล'])
        self.table.reload()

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
