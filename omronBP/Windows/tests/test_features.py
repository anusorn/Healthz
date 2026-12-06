"""Dates, day grouping layout, Google Sheets mapping (mocked HTTP layer), zoom and report generation."""
import json, os, sqlite3, struct, sys
from datetime import datetime, timezone, timedelta
from unittest import mock
import pytest

os.environ.setdefault('MPLBACKEND', 'Agg')
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))
import test_windows  # noqa: F401  (installs bleak/tkinter stubs if needed)
import omron_bp_windows as W
import sheets_sync as S
import zoom_state as Z

# ---------- dates ----------
def test_ts_store_is_iso_with_offset():
    s = W.ts_store(datetime(2026, 11, 2, 22, 51, 0, tzinfo=timezone(timedelta(hours=7))))
    assert s == '2026-11-02T22:51:00+07:00'

def test_ts_store_naive_gets_local_offset():
    s = W.ts_store(datetime(2026, 11, 2, 22, 51))
    assert s.startswith('2026-11-02T22:51:00') and ('+' in s[19:] or '-' in s[19:])

@pytest.mark.parametrize('raw', ['2026-11-02 22:51:00', '2026-11-02T22:51:00+07:00'])
def test_display_full_date_old_and_new_rows(raw):
    assert W.ts_display(raw) == '02/11/2026 22:51'
    assert '2026' in W.ts_display(raw)

def test_chart_label_two_lines():
    assert W.ts_chart('2026-11-02T22:51:00+07:00') == '02/11/26\n22:51'

def test_sqlite_roundtrip_full_date(tmp_path, monkeypatch):
    monkeypatch.setattr(W, 'DB_PATH', str(tmp_path / 'bp.db')); W.db_init()
    d = bytes([0x02]) + struct.pack('<HHH', 120, 80, 93) + struct.pack('<HBBBBB', 2026, 11, 2, 22, 51, 0)
    W.db_save(W.parse_bpm(d))
    m = W.recent()[0][0]
    assert m.startswith('2026-11-02T22:51:00') and W.ts_display(m) == '02/11/2026 22:51'

def test_migration_adds_synced_to_old_db(tmp_path, monkeypatch):
    p = tmp_path / 'old.db'
    con = sqlite3.connect(p)
    con.execute("""CREATE TABLE readings (id INTEGER PRIMARY KEY AUTOINCREMENT, measured_at TEXT,
        received_at TEXT NOT NULL, systolic REAL, diastolic REAL, map REAL, pulse REAL,
        unit TEXT, user_id INTEGER, status INTEGER, UNIQUE(measured_at, systolic, diastolic, pulse))""")
    con.execute("INSERT INTO readings (measured_at, received_at, systolic) VALUES ('2026-01-01 08:00:00','2026-01-01 08:00:05',120)")
    con.commit(); con.close()
    monkeypatch.setattr(W, 'DB_PATH', str(p)); W.db_init(); W.db_init()
    cols = [c[1] for c in sqlite3.connect(p).execute('PRAGMA table_info(readings)')]
    assert 'synced' in cols and W.ts_display(W.recent()[0][0]) == '01/01/2026 08:00'

# ---------- day grouping layout ----------
@pytest.mark.parametrize('days', [[1], [2, 1, 3], [3, 3], [1, 1, 1, 1]])
def test_bar_positions_gaps(days):
    centers, blocks = W.compute_bar_positions(days)
    assert len(centers) == sum(days) and len(blocks) == len(days)
    for (a0, a1), (b0, b1) in zip(blocks, blocks[1:]):
        assert b0 - a1 == pytest.approx(W.DAY_GAP)
    i = 0
    for n, (x0, x1) in zip(days, blocks):
        cs = centers[i:i + n]; i += n
        assert all(c2 - c1 == pytest.approx(W.CLUSTER) for c1, c2 in zip(cs, cs[1:]))   # contiguous
        assert x1 - x0 == pytest.approx(n * W.CLUSTER)

def test_group_days_mixed_formats():
    rows = [('2026-11-01 08:00:00', '', 1, 1, 1, 0), ('2026-11-01T20:00:00+07:00', '', 1, 1, 1, 0),
            ('2026-11-02T08:00:00+07:00', '', 1, 1, 1, 0)]
    assert [len(g) for _, g in W.group_days(rows)] == [2, 1]

def test_chart_day_labels_and_bands():
    from matplotlib.figure import Figure
    ax = Figure().add_subplot()
    rows = [('2026-11-01T08:00:00+07:00', '', 120, 80, 70, 0), ('2026-11-01T20:00:00+07:00', '', 118, 78, 68, 0),
            ('2026-11-02T08:00:00+07:00', '', 125, 82, 72, 0)]
    W.draw_chart(ax, rows)
    texts = [t.get_text() for t in ax.texts]
    assert '01/11/26' in texts and '02/11/26' in texts
    assert '08:00' in texts and '20:00' in texts          # HH:mm drawn on each reading
    assert [t.get_text() for t in ax.get_xticklabels()] == []   # no time ticks on the axis

@pytest.mark.parametrize('days', [[1], [6], [2, 1, 3], [12], [1, 1, 1, 1]])
def test_day_positions_by_reading_index(days):
    centers, blocks, steps = W.compute_day_positions(days)
    assert len(centers) == sum(days) and len(blocks) == len(days) == len(steps)
    for (a0, a1), (b0, b1) in zip(blocks, blocks[1:]):
        assert b0 - a1 == pytest.approx(W.DAY_GAP)
    i = 0
    for n, (x0, x1), step in zip(days, blocks, steps):
        assert x1 - x0 == pytest.approx(W.DAY_WIDTH)                 # every day has the same width
        cs = centers[i:i + n]; i += n
        assert cs[0] == pytest.approx(x0 + W.DAY_PAD)                 # first reading just inside the day
        assert step == pytest.approx((W.DAY_WIDTH - W.DAY_PAD) / n)
        assert all(c2 - c1 == pytest.approx(step) for c1, c2 in zip(cs, cs[1:]))   # evenly spaced by order
        assert x1 - cs[-1] == pytest.approx(step)                    # one empty step after the last reading

def test_x_ignores_clock_time():
    from matplotlib.figure import Figure
    ax = Figure().add_subplot()
    times = ['08:00', '08:30', '09:00', '16:00', '19:00', '21:00']
    rows = [('2026-11-20T%s:00+07:00' % t, '', 120, 80, 70, 0) for t in times]
    W.draw_chart(ax, rows)
    labels = [t for t in ax.texts if t.get_text() in times]
    xs = [t.get_position()[0] for t in labels]
    assert [t.get_text() for t in labels] == times
    gaps = [b - a for a, b in zip(xs, xs[1:])]
    assert all(g == pytest.approx(gaps[0]) for g in gaps)

def test_time_label_and_ui_state(tmp_path):
    assert W.time_label('2026-11-20T21:00:00+07:00') == '21:00'
    assert W.time_label('') == ''
    p = str(tmp_path / 'ui.json')
    assert W.load_ui_state(p) == {}
    W.save_ui_state({'graph_visible': True}, p)
    assert W.load_ui_state(p) == {'graph_visible': True}
    (tmp_path / 'bad.json').write_text('{not json')
    assert W.load_ui_state(str(tmp_path / 'bad.json')) == {}

# ---------- Google Sheets (mocked) ----------
ROW = ('2026-11-02T22:51:00+07:00', '2026-11-02T22:51:05+07:00', 120.0, 80.0, 93.0, 72.0, 'mmHg', 1, 5)

def test_row_mapping():
    v = S.row_to_values(ROW)
    assert v == ['02/11/2026 22:51:00', '02/11/2026 22:51:05', 120.0, 80.0, 93.0, 72.0, 'mmHg', 1, 5,
                 'ขยับตัว, ชีพจรผิดจังหวะ']
    assert len(v) == len(S.HEADER) and S.HEADER[0] == 'วันที่และเวลาที่วัด'

def test_mapping_nulls_and_legacy_date():
    v = S.row_to_values(('2026-01-01 08:00:00', '2026-01-01 08:00:05', 120, 80, None, None, 'mmHg', None, None))
    assert v[0] == '01/01/2026 08:00:00' and v[4] == '' and v[9] == ''

def test_pick_oldest_duplicate_rule():
    files = [{'id': 'b', 'createdTime': '2026-02-01T00:00:00Z'}, {'id': 'a', 'createdTime': '2026-01-01T00:00:00Z'},
             {'id': 'c', 'createdTime': '2026-01-01T00:00:00Z'}]
    assert S.pick_oldest(files) == 'a' and S.pick_oldest([]) is None

def _services(files):
    drive, sheets = mock.MagicMock(), mock.MagicMock()
    drive.files().list().execute.return_value = {'files': files}
    sheets.spreadsheets().create().execute.return_value = {'spreadsheetId': 'NEW', 'sheets': [{'properties': {'sheetId': 7}}]}
    return drive, sheets

def test_find_existing_uses_oldest_and_caches(tmp_path):
    drive, sheets = _services([{'id': 'new', 'createdTime': '2026-03-01T00:00:00Z'},
                               {'id': 'old', 'createdTime': '2025-01-01T00:00:00Z'}])
    cache = tmp_path / 'c.json'
    assert S.find_or_create(drive, sheets, str(cache)) == 'old'
    q = drive.files().list.call_args.kwargs['q']
    assert "name = 'Omron HEM-7600T BP Readings'" in q and 'trashed = false' in q and S.SHEET_MIME in q
    assert json.loads(cache.read_text())['spreadsheet_id'] == 'old'
    drive.files().list.reset_mock()
    assert S.find_or_create(drive, sheets, str(cache)) == 'old'
    drive.files().list.assert_not_called()

def test_create_when_missing_writes_header(tmp_path):
    drive, sheets = _services([])
    assert S.find_or_create(drive, sheets, str(tmp_path / 'c.json')) == 'NEW'
    body = sheets.spreadsheets().create.call_args.kwargs['body']
    assert body['properties']['title'] == S.SHEET_NAME
    assert [t['properties']['title'] for t in body['sheets']] == ['readings', 'daily_summary']
    calls = [c.kwargs for c in sheets.spreadsheets().values().update.call_args_list]
    assert any(c.get('body') == {'values': [S.HEADER]} for c in calls)

def _db(tmp_path, monkeypatch, stamps):
    monkeypatch.setattr(W, 'DB_PATH', str(tmp_path / 'bp.db')); W.db_init()
    for i, ts in enumerate(stamps):
        d = bytes([0x02]) + struct.pack('<HHH', 110 + i, 70, 80) + struct.pack('<HBBBBB', *ts)
        W.db_save(W.parse_bpm(d))
    return W.DB_PATH

def test_sync_flat_ascending_no_blank_rows(tmp_path, monkeypatch):
    db = _db(tmp_path, monkeypatch, [(2026, 11, 3, 8, 0, 0), (2026, 11, 1, 8, 0, 0), (2026, 11, 2, 20, 0, 0), (2026, 11, 2, 8, 0, 0)])
    sheets = mock.MagicMock()
    assert S.sync_pending(db, sheets, 'SID', tab_id=7) == 4
    kw = sheets.spreadsheets().values().append.call_args.kwargs
    vals = kw['body']['values']
    assert kw['valueInputOption'] == 'USER_ENTERED'
    assert all(any(c != '' for c in r) for r in vals)      # no empty / spacer rows
    keys = [datetime.strptime(r[0], '%d/%m/%Y %H:%M:%S') for r in vals]
    assert keys == sorted(keys)                            # oldest first
    assert S.sync_pending(db, sheets, 'SID') == 0           # marked synced

def test_sync_failure_leaves_rows_pending(tmp_path, monkeypatch):
    db = _db(tmp_path, monkeypatch, [(2026, 11, 1, 8, 0, 0)])
    sheets = mock.MagicMock()
    sheets.spreadsheets().values().append().execute.side_effect = RuntimeError('HTTP 503')
    with pytest.raises(RuntimeError): S.sync_pending(db, sheets, 'SID')
    assert len(S.pending_values(db)[1]) == 1

def test_sync_noop_when_not_configured(tmp_path, monkeypatch):
    monkeypatch.setattr(S, 'CONFIG', str(tmp_path / 'missing.json'))
    assert S.sync_now('x.db') == 0 and S.sync_async('x.db') is None

# ---------- zoom ----------
def test_zoom_steps_and_clamp():
    z = Z.ZoomState()
    assert z.zoom_in() == 1.25 and z.zoom_out() == 1.0
    for _ in range(20): z.zoom_in()
    assert z.zoom == 4.0
    for _ in range(40): z.zoom_out()
    assert z.zoom == 0.25 and z.percent == 25
    assert z.reset() == 1.0 and Z.ZoomState(9).zoom == 4.0

def test_fit_width():
    z = Z.ZoomState()
    assert z.fit_width(1169, 1000, margin=10) == pytest.approx(980 / 1169)
    assert z.fit_width(100, 10000) == 4.0 and z.fit_width(0, 500) == 4.0

def test_scaled_size_and_tk_factors():
    assert Z.scaled_size(1169, 827, 0.5) == (584, 414)
    assert Z.tk_zoom_factors(1.0) == (1, 1) and Z.tk_zoom_factors(2.0) == (2, 1)
    n, d = Z.tk_zoom_factors(1.25); assert n / d == pytest.approx(1.25)
    n, d = Z.tk_zoom_factors(0.8); assert abs(n / d - 0.8) < 0.02

def test_generate_report_pages(tmp_path):
    import report_viewer
    rows = [('2026-11-%02dT08:00:00+07:00' % (i + 1), '', 120, 80, 70, 0) for i in range(15)]
    pdf, pngs = report_viewer.generate_report(rows, str(tmp_path), W.draw_chart)
    assert os.path.getsize(pdf) > 1000 and len(pngs) == 2 and all(os.path.exists(p) for p in pngs)
