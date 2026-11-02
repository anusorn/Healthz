"""Omron HEM-7600T BLE reader สำหรับ Windows (bleak + SQLite + matplotlib)

ใช้งาน:
  python omron_bp_windows.py scan     สแกนรอค่าจากเครื่อง (Ctrl+C เพื่อหยุด)
  python omron_bp_windows.py graph    แสดงกราฟ 10 ครั้งล่าสุด
  python omron_bp_windows.py list     แสดงรายการ 10 ครั้งล่าสุด

จับคู่ครั้งแรก: ปิดเครื่อง แล้วกดปุ่ม Connection ค้าง 3-5 วินาทีจน P กะพริบ จากนั้นรัน scan
เครื่องจะเชื่อมต่อแค่ช่วงสั้นๆ ตอนส่งค่า โปรแกรมจะสแกนใหม่เองหลังตัดการเชื่อมต่อ
"""
import asyncio, os, sqlite3, struct, sys
from datetime import datetime

from bleak import BleakClient, BleakScanner

NAME_KEYS = ('7600', 'EVOLV', 'BLESMART', 'OMRON', 'BP7000')
BPS = '00001810-0000-1000-8000-00805f9b34fb'
BPM = '00002a35-0000-1000-8000-00805f9b34fb'
DB_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'bp_readings.db')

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
    if r['timestamp']: out += '  เวลา %s' % r['timestamp'].strftime('%Y-%m-%d %H:%M')
    w = [t for b, t in WARN if (r['status'] or 0) & b]
    if w: out += '  ⚠ ' + ', '.join(w)
    return out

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
    con.commit(); con.close()

def db_save(r):
    rd = lambda v: None if v is None else round(v, 1)
    con = sqlite3.connect(DB_PATH)
    cur = con.execute("""INSERT OR IGNORE INTO readings
        (measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status)
        VALUES (?,?,?,?,?,?,?,?,?)""",
        (r['timestamp'].strftime('%Y-%m-%d %H:%M:%S') if r['timestamp'] else None,
         datetime.now().strftime('%Y-%m-%d %H:%M:%S'),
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

def on_bpm(_, data):
    try:
        r = parse_bpm(bytes(data))
    except Exception as e:
        print('แปลงข้อมูลไม่ได้:', e, bytes(data).hex()); return
    saved = db_save(r)
    print(fmt(r), '(บันทึกแล้ว)' if saved else '(มีในฐานข้อมูลแล้ว)')

async def scan_loop():
    print('กำลังสแกนหาเครื่อง Omron... กด START/STOP ที่เครื่องเพื่อวัด (Ctrl+C หยุด)')
    while True:
        dev = await BleakScanner.find_device_by_filter(is_omron, timeout=30)
        if not dev:
            continue
        print('พบเครื่อง: %s (%s) กำลังเชื่อมต่อ...' % (dev.name, dev.address))
        done = asyncio.Event()
        try:
            async with BleakClient(dev, disconnected_callback=lambda c: done.set()) as client:
                try:
                    await client.pair()
                except Exception:
                    pass
                await client.start_notify(BPM, on_bpm)
                print('เชื่อมต่อแล้ว รอค่า...')
                try:
                    await asyncio.wait_for(done.wait(), timeout=60)
                except asyncio.TimeoutError:
                    pass
        except Exception as e:
            print('เชื่อมต่อไม่สำเร็จ:', e)
        print('ตัดการเชื่อมต่อ สแกนใหม่...')
        await asyncio.sleep(1)

# ---------------- กราฟ ----------------
LEVELS = (('ต่ำ', '#3498db'), ('ปกติ', '#2ecc71'), ('ค่อนข้างสูง', '#f39c12'), ('สูง', '#e74c3c'))
PULSE_COLOR = '#95a5a6'

def bp_level(s, d):
    s = s or 0; d = d or 0
    if s >= 140 or d >= 90: return 3
    if s >= 120 or d >= 80: return 2
    if (s and s < 90) or (d and d < 60): return 0
    return 1

def show_graph(n=10):
    import matplotlib.pyplot as plt
    from matplotlib.patches import Patch
    plt.rcParams['font.family'] = ['Tahoma', 'Leelawadee UI', 'DejaVu Sans']
    rows = list(reversed(recent(n)))
    fig, ax = plt.subplots(figsize=(max(6, len(rows) * 1.1), 5))
    if not rows:
        ax.text(0.5, 0.5, 'ยังไม่มีข้อมูล', ha='center', va='center', transform=ax.transAxes)
    bw = 0.27
    for i, (m, rc, s, d, pl, st) in enumerate(rows):
        col = LEVELS[bp_level(s, d)][1]
        for j, (v, c, a, lab) in enumerate(((s, col, 1.0, 'SY'), (d, col, 0.55, 'DI'),
                                             (pl, PULSE_COLOR, 1.0, 'HR'))):
            if v is None: continue
            x = i + (j - 1) * bw
            ax.bar(x, v, bw * 0.95, color=c, alpha=a)
            ax.text(x, v + 2, '%g' % round(v), ha='center', va='bottom', fontsize=8, fontweight='bold')
            ax.text(x, -4, lab, ha='center', va='top', fontsize=7, color='#444')
    ax.axhline(120, color='#e67e22', ls='--', lw=0.8)
    ax.axhline(80, color='#3498db', ls='--', lw=0.8)
    ax.set_xticks(range(len(rows)))
    ax.set_xticklabels([(m or rc or '')[5:16].replace(' ', '\n') for m, rc, *_ in rows], fontsize=8)
    ax.tick_params(axis='x', pad=14)
    ax.set_ylim(0, 210)
    ax.set_ylabel('mmHg / ครั้งต่อนาที')
    ax.set_title('ความดันโลหิต Omron HEM-7600T')
    handles = [Patch(color=c, label=t) for t, c in LEVELS] + [Patch(color=PULSE_COLOR, label='ชีพจร (HR)')]
    ax.legend(handles=handles, loc='upper left', fontsize=8, ncol=5,
              title='ต่ำ <90/60  ปกติ <120/80  ค่อนข้างสูง 120-139/80-89  สูง ≥140/90\n'
                    'SY=ตัวบน  DI=ตัวล่าง(จาง)  HR=ชีพจร', title_fontsize=7)
    plt.tight_layout()
    plt.show()

def show_list(n=10):
    for m, rc, s, d, pl, st in recent(n):
        g = lambda v: '-' if v is None else '%g' % v
        print('%s  %s/%s  ชีพจร %s%s' % (m or rc, g(s), g(d), g(pl), '  ⚠' if st else ''))

def main():
    db_init()
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'scan'
    if cmd == 'graph': show_graph()
    elif cmd == 'list': show_list()
    else:
        try: asyncio.run(scan_loop())
        except KeyboardInterrupt: print('\nหยุดแล้ว')

if __name__ == '__main__':
    main()
