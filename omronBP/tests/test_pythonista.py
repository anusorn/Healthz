"""Tests for iOS/omron_bp_pythonista.py on a PC.

Pythonista-only modules (cb, ui, objc_util) are stubbed, and only the pure
top-level functions and constants are loaded via ast, so db_init(), the
OmronDelegate and app.present() are never executed. The script itself is not
modified.
"""
import ast, math, os, struct, sys, types
from datetime import datetime
import pytest

SCRIPT = os.path.join(os.path.dirname(__file__), '..', 'iOS', 'omron_bp_pythonista.py')


def _load():
    for name in ('cb', 'ui', 'objc_util'):
        m = types.ModuleType(name)
        m.View = object
        m.on_main_thread = lambda f: f
        sys.modules.setdefault(name, m)
    tree = ast.parse(open(SCRIPT, encoding='utf-8').read())
    ui_classes = {n.name for n in tree.body if isinstance(n, ast.ClassDef)
                  and any(isinstance(b, ast.Attribute) and getattr(b.value, 'id', '') == 'ui' for b in n.bases)}
    classes = ui_classes | {'OmronDelegate'}
    keep = [n for n in tree.body if isinstance(n, (ast.Import, ast.ImportFrom, ast.FunctionDef, ast.Assign, ast.ClassDef))
            and not (isinstance(n, ast.ClassDef) and n.name in classes)
            and not (isinstance(n, ast.Assign) and isinstance(n.value, ast.Call)
                     and getattr(n.value.func, 'id', '') in classes)]
    ns = {'__name__': 'pythonista_core'}
    exec(compile(ast.Module(body=keep, type_ignores=[]), SCRIPT, 'exec'), ns)
    return types.SimpleNamespace(**ns)

P = _load()

def sf(m, e=0):
    return ((e & 0xF) << 12) | (m & 0x0FFF)

def pkt(flags, s, d, mp, ts=None, pulse=None, uid=None, status=None):
    b = bytes([flags]) + struct.pack('<HHH', s, d, mp)
    if ts: b += struct.pack('<HBBBBB', *ts)
    if pulse is not None: b += struct.pack('<H', pulse)
    if uid is not None: b += bytes([uid])
    if status is not None: b += struct.pack('<H', status)
    return b

# ---- sfloat ----
@pytest.mark.parametrize('code', [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801])
def test_sfloat_nan_codes(code):
    assert math.isnan(P.sfloat(code))

def test_sfloat_basic(): assert P.sfloat(sf(120)) == 120
def test_sfloat_negative_mantissa(): assert P.sfloat(0x0FFF) == -1
def test_sfloat_negative_exponent(): assert P.sfloat(sf(160, -1)) == pytest.approx(16.0)
def test_sfloat_neg_exp2(): assert P.sfloat(sf(1234, -2)) == pytest.approx(12.34)
def test_sfloat_positive_exponent(): assert P.sfloat(sf(12, 1)) == 120

# ---- parse_bpm ----
@pytest.mark.parametrize('flags', range(0, 32))
def test_parse_all_flag_combos(flags):
    d = pkt(flags, sf(120), sf(80), sf(93),
            ts=(2026, 11, 1, 21, 5, 30) if flags & 2 else None,
            pulse=sf(72) if flags & 4 else None,
            uid=2 if flags & 8 else None,
            status=0x0005 if flags & 0x10 else None)
    r = P.parse_bpm(d)
    assert r['unit'] == ('kPa' if flags & 1 else 'mmHg')
    assert (r['systolic'], r['diastolic'], r['map']) == (120, 80, 93)
    assert ('timestamp' in r) == bool(flags & 2)
    if flags & 2: assert r['timestamp'] == datetime(2026, 11, 1, 21, 5, 30)
    assert r.get('pulse') == (72 if flags & 4 else None)
    assert r.get('user_id') == (2 if flags & 8 else None)
    if flags & 0x10:
        assert r['status']['body_movement'] and r['status']['irregular_pulse']
    else:
        assert 'status' not in r

def test_parse_kpa_conversion():
    r = P.parse_bpm(pkt(0x01, sf(160, -1), sf(107, -1), 0x07FF))
    assert r['unit'] == 'kPa'
    assert P.to_mmhg(r['systolic'], 'kPa') == pytest.approx(120.0, abs=0.1)
    assert P.to_mmhg(r['diastolic'], 'kPa') == pytest.approx(80.3, abs=0.1)
    assert math.isnan(r['map'])

@pytest.mark.parametrize('bit,key', [(0x01, 'body_movement'), (0x02, 'cuff_loose'),
                                     (0x04, 'irregular_pulse'), (0x20, 'bad_position')])
def test_status_bits(bit, key):
    st = P.parse_bpm(pkt(0x10, sf(120), sf(80), sf(93), status=bit))['status']
    assert st[key] and sum(bool(v) for k, v in st.items() if k != 'pulse_range') == 1

def test_status_pulse_range():
    assert P.parse_bpm(pkt(0x10, sf(1), sf(1), sf(1), status=0x10))['status']['pulse_range'] == 2

def test_invalid_timestamp_is_none():
    assert P.parse_bpm(pkt(0x02, sf(1), sf(1), sf(1), ts=(0, 0, 0, 0, 0, 0)))['timestamp'] is None

def test_fmt_warning():
    r = P.parse_bpm(pkt(0x14, sf(120), sf(80), sf(93), pulse=sf(72), status=4))
    assert '120/80' in P.fmt(r) and 'ชีพจรผิดจังหวะ' in P.fmt(r)

# ---- bp_level ----
@pytest.mark.parametrize('s,d,lv', [(85, 70, 0), (110, 55, 0), (110, 70, 1), (119, 79, 1),
                                    (120, 70, 2), (110, 80, 2), (139, 89, 2),
                                    (140, 70, 3), (110, 90, 3), (None, None, 1)])
def test_bp_level(s, d, lv):
    assert P.bp_level(s, d) == lv

# ---- SQLite ----
@pytest.fixture
def db(tmp_path):
    P.parse_bpm.__globals__['DB_PATH'] = str(tmp_path / 'bp.db')
    P.db_init()
    return tmp_path / 'bp.db'

def test_db_save_and_duplicate(db):
    r = P.parse_bpm(pkt(0x1E, sf(120), sf(80), sf(93), ts=(2026, 11, 1, 21, 5, 30), pulse=sf(72), uid=1, status=4))
    assert P.db_save(r) == 1
    assert P.db_save(r) == 0
    rows = P.recent()
    assert rows[0][0].startswith('2026-11-01T21:05:30') and rows[0][2:] == (120.0, 80.0, 72, 4)

def test_db_save_kpa_stored_as_mmhg(db):
    r = P.parse_bpm(pkt(0x03, sf(160, -1), sf(107, -1), 0x07FF, ts=(2026, 1, 1, 8, 0, 0)))
    P.db_save(r)
    m, rc, s, d, pl, st = P.recent()[0]
    assert (s, d, pl, st) == (120.0, 80.3, None, None)

def test_recent_order_and_limit(db):
    for i in range(12):
        P.db_save(P.parse_bpm(pkt(0x02, sf(100 + i), sf(70), sf(80), ts=(2026, 1, 1 + i, 8, 0, 0))))
    rows = P.recent()
    assert len(rows) == 10 and rows[0][2] == 111 and rows[-1][2] == 102
    assert len(P.recent(3)) == 3

# ---- dates / grouping / zoom / sheets ----
@pytest.mark.parametrize('raw', ['2026-11-02 22:51:00', '2026-11-02T22:51:00+07:00'])
def test_full_date_display(raw):
    assert P.ts_display(raw) == '02/11/2026 22:51' and P.ts_chart(raw) == '02/11/26\n22:51'

def test_iso_store():
    from datetime import timezone, timedelta
    assert P.ts_store(datetime(2026, 11, 2, 22, 51, tzinfo=timezone(timedelta(hours=7)))) == '2026-11-02T22:51:00+07:00'

def test_db_migration_adds_synced(db):
    import sqlite3
    P.db_init()
    assert 'synced' in [c[1] for c in sqlite3.connect(str(db)).execute('PRAGMA table_info(readings)')]

@pytest.mark.parametrize('days', [[1], [2, 1, 3], [4, 4]])
def test_day_gap(days):
    c, b = P.compute_bar_positions(days)
    assert all(y0 - x1 == P.DAY_GAP for (_, x1), (y0, _) in zip(b, b[1:]))
    i = 0
    for n in days:
        cs = c[i:i + n]; i += n
        assert all(q - p == P.CLUSTER for p, q in zip(cs, cs[1:]))

def test_table_items_sections_and_spacer():
    rows = [('2026-11-02T08:00:00+07:00', '', 120.0, 80.0, 70.0, None),
            ('2026-11-01T20:00:00+07:00', '', 118.0, 78.0, 68.0, 4),
            ('2026-11-01 08:00:00', '', 110.0, 70.0, 65.0, None)]
    it = P.table_items(rows)
    assert it[0] == '📅 02/11/2026' and it[2] == '' and it[3] == '📅 01/11/2026' and len(it) == 6
    assert '02/11/2026 08:00' in it[1]

def test_zoom_state():
    z = P.ZoomState()
    assert z.zoom_in() == 1.25 and z.zoom_out() == 1.0
    for _ in range(30): z.zoom_out()
    assert z.zoom == 0.25
    assert z.fit_width(1000, 500) == 0.5 and z.fit_width(10, 1000) == 4.0

def test_sheets_payload_and_post():
    r = P.parse_bpm(pkt(0x1E, sf(120), sf(80), sf(93), ts=(2026, 11, 2, 22, 51, 0), pulse=sf(72), uid=1, status=5))
    pl = P.sheets_payload(r)
    assert pl['measured_at'].startswith('2026-11-02T22:51:00') and pl['status'] == 5
    assert pl['status_text'] == 'ขยับตัว, ชีพจรผิดจังหวะ' and (pl['systolic'], pl['pulse']) == (120, 72)
    g = P.sheets_post.__globals__
    assert P.sheets_post(r) is False            # not configured -> no-op
    sent = []
    g['SHEETS_WEBAPP_URL'] = 'https://example.invalid/exec'
    try:
        class R:
            def read(self): return b'ok'
        assert P.sheets_post(r, urlopen=lambda req, timeout: sent.append(req) or R()) is True
        import time; time.sleep(0.2)
        assert sent and b'"systolic": 120' in sent[0].data
    finally:
        g['SHEETS_WEBAPP_URL'] = ''
