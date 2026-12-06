"""Fallback (no radio): feed emulator-encoded packets straight into the Windows app pipeline
(parse_bpm -> db_save -> recent -> chart). Run: python -m pytest mock_pipeline_test.py"""
import os, sys, types
from datetime import datetime
os.environ.setdefault('MPLBACKEND', 'Agg')
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'Windows'))
sys.path.insert(0, HERE)
for name in ('bleak',):
    try: __import__(name)
    except ImportError:
        m = types.ModuleType(name); m.BleakClient = m.BleakScanner = None; sys.modules[name] = m
try: import tkinter  # noqa
except ImportError:
    t = types.ModuleType('tkinter'); t.ttk = types.ModuleType('tkinter.ttk'); sys.modules['tkinter'] = t; sys.modules['tkinter.ttk'] = t.ttk
import omron_bp_windows as W
from omron_emulator import encode_reading, NAME

def test_emulator_name_matches_app_filters():
    assert any(k in NAME.upper() for k in W.NAME_KEYS) and 'BLESMART' in NAME.upper() and '7600' in NAME

def test_packet_flags_and_parse():
    d = encode_reading(116, 74, 66, datetime(2026, 11, 2, 22, 0, 0), 1, 0)
    assert d[0] == 0x1E and len(d) == 19
    r = W.parse_bpm(d)
    assert (r['systolic'], r['diastolic'], r['pulse'], r['user_id'], r['status']) == (116, 74, 66, 1, 0)
    assert W.bp_level(r['systolic'], r['diastolic']) == 1

def test_full_pipeline(tmp_path, monkeypatch):
    monkeypatch.setattr(W, 'DB_PATH', str(tmp_path / 'bp.db')); W.db_init()
    for i in range(3):
        assert W.db_save(W.parse_bpm(encode_reading(110 + i, 70, 65, datetime(2026, 11, 2, 8 + i, 0, 0)))) == 1
    assert W.db_save(W.parse_bpm(encode_reading(110, 70, 65, datetime(2026, 11, 2, 8, 0, 0)))) == 0
    rows = W.recent()
    assert len(rows) == 3 and rows[0][2] == 112
    from matplotlib.figure import Figure
    ax = Figure().add_subplot(); W.draw_chart(ax, list(reversed(rows)))
    assert [t.get_text() for t in ax.texts].count('SY') == 3

def test_ble_callback_path(tmp_path, monkeypatch):
    monkeypatch.setattr(W, 'DB_PATH', str(tmp_path / 'bp.db')); W.db_init()
    monkeypatch.setattr(W.sheets_sync, 'load_config', lambda: None)
    got = []
    worker = W.BLEWorker.__new__(W.BLEWorker)
    worker.on_status = got.append; worker.on_reading = lambda r, s: got.append((r['systolic'], s))
    worker._on_bpm(None, bytearray(encode_reading(117, 77, 70, datetime(2026, 11, 2, 9, 0, 0))))
    assert got == [(117, 1)]
