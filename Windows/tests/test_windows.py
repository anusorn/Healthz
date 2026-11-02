"""Tests for Windows/omron_bp_windows.py. Chart is rendered headless (Agg); no Tk window is opened."""
import os, struct, sys, types
from datetime import datetime
import pytest

os.environ.setdefault('MPLBACKEND', 'Agg')
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))
# bleak / tkinter are only needed at runtime; stub them if missing so the import works on CI.
try:
    import bleak  # noqa
except ImportError:
    m = types.ModuleType('bleak'); m.BleakClient = m.BleakScanner = None; sys.modules['bleak'] = m
try:
    import tkinter  # noqa
except ImportError:
    tk = types.ModuleType('tkinter'); tk.ttk = types.ModuleType('tkinter.ttk')
    sys.modules['tkinter'] = tk; sys.modules['tkinter.ttk'] = tk.ttk
import omron_bp_windows as W

def sf(m, e=0): return ((e & 0xF) << 12) | (m & 0x0FFF)

def pkt(flags, s, d, mp, ts=None, pulse=None, uid=None, status=None):
    b = bytes([flags]) + struct.pack('<HHH', s, d, mp)
    if ts: b += struct.pack('<HBBBBB', *ts)
    if pulse is not None: b += struct.pack('<H', pulse)
    if uid is not None: b += bytes([uid])
    if status is not None: b += struct.pack('<H', status)
    return b

@pytest.mark.parametrize('code', [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801])
def test_sfloat_nan_codes_are_none(code): assert W.sfloat(code) is None
def test_sfloat_negative(): assert W.sfloat(0x0FFF) == -1
def test_sfloat_neg_exp(): assert W.sfloat(sf(160, -1)) == pytest.approx(16.0)

@pytest.mark.parametrize('flags', range(0, 32))
def test_parse_all_flags(flags):
    r = W.parse_bpm(pkt(flags, sf(120), sf(80), sf(93),
                        ts=(2026, 11, 1, 21, 5, 30) if flags & 2 else None,
                        pulse=sf(72) if flags & 4 else None,
                        uid=1 if flags & 8 else None, status=4 if flags & 0x10 else None))
    k = 7.50062 if flags & 1 else 1
    assert r['systolic'] == pytest.approx(120 * k)
    assert r['timestamp'] == (datetime(2026, 11, 1, 21, 5, 30) if flags & 2 else None)
    assert r['pulse'] == (72 if flags & 4 else None)
    assert r['user_id'] == (1 if flags & 8 else None)
    assert r['status'] == (4 if flags & 0x10 else None)

def test_kpa_to_mmhg():
    r = W.parse_bpm(pkt(1, sf(160, -1), sf(107, -1), 0x07FF))
    assert r['systolic'] == pytest.approx(120.0, abs=0.1) and r['map'] is None

def test_fmt_warnings():
    assert 'ผ้าพันแขนหลวม' in W.fmt(W.parse_bpm(pkt(0x10, sf(120), sf(80), sf(93), status=2)))

@pytest.mark.parametrize('s,d,lv', [(85, 70, 0), (110, 55, 0), (110, 70, 1), (120, 70, 2),
                                    (110, 80, 2), (140, 70, 3), (110, 90, 3), (None, None, 1)])
def test_bp_level(s, d, lv): assert W.bp_level(s, d) == lv

@pytest.fixture
def db(tmp_path, monkeypatch):
    monkeypatch.setattr(W, 'DB_PATH', str(tmp_path / 'bp.db')); W.db_init()

def test_db_duplicate_ignored(db):
    r = W.parse_bpm(pkt(0x06, sf(120), sf(80), sf(93), ts=(2026, 11, 1, 21, 5, 30), pulse=sf(72)))
    assert W.db_save(r) == 1 and W.db_save(r) == 0
    assert W.recent()[0][2:5] == (120.0, 80.0, 72)

def test_recent_limit(db):
    for i in range(12):
        W.db_save(W.parse_bpm(pkt(2, sf(100 + i), sf(70), sf(80), ts=(2026, 1, 1 + i, 8, 0, 0))))
    rows = W.recent(); assert len(rows) == 10 and rows[0][2] == 111

def test_chart_headless(tmp_path):
    from matplotlib.figure import Figure
    fig = Figure(); ax = fig.add_subplot()
    rows = [('2026-11-01 08:00:00', '', 85, 55, 60, 0), ('2026-11-02 08:00:00', '', 118, 76, 70, 0),
            ('2026-11-03 08:00:00', '', 130, 85, 75, 0), ('2026-11-04 08:00:00', '', 150, 95, None, 4)]
    W.draw_chart(ax, rows)
    texts = [t.get_text() for t in ax.texts]
    assert texts.count('SY') == 4 and texts.count('DI') == 4 and texts.count('HR') == 3
    assert '150' in texts and '95' in texts
    cols = [p.get_facecolor()[:3] for p in ax.patches]
    from matplotlib.colors import to_rgb
    for c in ('#3498db', '#2ecc71', '#f39c12', '#e74c3c', '#95a5a6'):
        assert any(all(abs(x - y) < 1e-3 for x, y in zip(cc, to_rgb(c))) for cc in cols), c
    assert {l.get_ydata()[0] for l in ax.lines} == {120, 80}
    assert len(ax.get_legend().get_texts()) == 5
    fig.savefig(tmp_path / 'chart.png'); assert (tmp_path / 'chart.png').stat().st_size > 1000

def test_chart_empty():
    from matplotlib.figure import Figure
    ax = Figure().add_subplot(); W.draw_chart(ax, [])
    assert any('ยังไม่มีข้อมูล' in t.get_text() for t in ax.texts)
