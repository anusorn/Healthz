"""Optional Google Sheets sync (Windows). SQLite stays the offline-first source of truth.

- One fixed spreadsheet everywhere: SHEET_NAME / tab SHEET_TAB. No picker, no typed spreadsheet ID.
- OAuth user flow (google-auth-oauthlib InstalledAppFlow), scopes drive.file + spreadsheets.
  Use the SAME OAuth client project on every platform so drive.file can see the shared sheet.
- find-or-create: Drive search name=SHEET_NAME, spreadsheet mimeType, trashed=false.
  Duplicates -> oldest createdTime wins. The ID is cached locally (sheets_cache.json).
- Unsynced rows (synced=0) are appended with valueInputOption=USER_ENTERED and marked synced=1.
- No-op if not configured: needs config.json {"enabled": true, "client_secret_file": "client_secret.json"}
  and the optional packages in requirements-sheets.txt. Credentials/tokens are gitignored.
"""
import json, os, sqlite3, threading
from datetime import datetime

SHEET_NAME = 'Omron HEM-7600T BP Readings'
SHEET_TAB = 'readings'
SCOPES = ['https://www.googleapis.com/auth/drive.file', 'https://www.googleapis.com/auth/spreadsheets']
SHEET_MIME = 'application/vnd.google-apps.spreadsheet'
HEADER = ['วันที่และเวลาที่วัด', 'received_at', 'systolic', 'diastolic', 'map', 'pulse',
          'unit', 'user_id', 'status', 'status_text']
DATE_FORMAT = 'dd/mm/yyyy hh:mm:ss'
SUMMARY_TAB = 'daily_summary'
SUMMARY_QUERY = ("=QUERY(readings!A:J, \"select toDate(A), count(C), avg(C), avg(D), avg(F) "
                 "where A is not null group by toDate(A) order by toDate(A) "
                 "label toDate(A) 'วันที่', count(C) 'ครั้ง', avg(C) 'SY เฉลี่ย', avg(D) 'DI เฉลี่ย', avg(F) 'HR เฉลี่ย'\", 1)")
WARN = ((0x01, 'ขยับตัว'), (0x02, 'ผ้าพันแขนหลวม'), (0x04, 'ชีพจรผิดจังหวะ'), (0x20, 'ตำแหน่งวัดไม่ถูก'))

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG = os.path.join(HERE, 'config.json')
TOKEN = os.path.join(HERE, 'token.json')
CACHE = os.path.join(HERE, 'sheets_cache.json')
_lock = threading.Lock()

# ---------- pure mapping (tested) ----------
def status_text(st):
    return ', '.join(t for b, t in WARN if (st or 0) & b)

def sheet_datetime(s):
    """ISO / legacy 'YYYY-MM-DD HH:MM:SS' -> 'dd/mm/yyyy HH:MM:SS' which USER_ENTERED parses as a real date-time."""
    if not s: return ''
    dt = datetime.fromisoformat(s)
    return dt.strftime('%d/%m/%Y %H:%M:%S')

def row_to_values(row):
    """row = (measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status)"""
    m, rc, s, d, mp, pl, unit, uid, st = row
    e = lambda v: '' if v is None else v
    return [sheet_datetime(m or rc), sheet_datetime(rc), e(s), e(d), e(mp), e(pl), e(unit), e(uid), e(st), status_text(st)]

def pick_oldest(files):
    """Deterministic duplicate rule: oldest createdTime, then id."""
    return sorted(files, key=lambda f: (f['createdTime'], f['id']))[0]['id'] if files else None

def find_or_create(drive, sheets, cache_path=CACHE):
    if os.path.exists(cache_path):
        with open(cache_path, encoding='utf-8') as f:
            sid = json.load(f).get('spreadsheet_id')
        if sid: return sid
    q = "name = '%s' and mimeType = '%s' and trashed = false" % (SHEET_NAME.replace("'", "\\'"), SHEET_MIME)
    files = drive.files().list(q=q, spaces='drive', fields='files(id,createdTime)', pageSize=100).execute().get('files', [])
    sid = pick_oldest(files)
    if not sid:
        body = {'properties': {'title': SHEET_NAME},
                'sheets': [{'properties': {'title': SHEET_TAB}}, {'properties': {'title': SUMMARY_TAB}}]}
        created = sheets.spreadsheets().create(body=body, fields='spreadsheetId,sheets.properties.sheetId').execute()
        sid = created['spreadsheetId']
        tab_id = created['sheets'][0]['properties']['sheetId']
        sheets.spreadsheets().values().update(spreadsheetId=sid, range='%s!A1' % SHEET_TAB,
            valueInputOption='RAW', body={'values': [HEADER]}).execute()
        sheets.spreadsheets().values().update(spreadsheetId=sid, range='%s!A1' % SUMMARY_TAB,
            valueInputOption='USER_ENTERED', body={'values': [[SUMMARY_QUERY]]}).execute()
        sheets.spreadsheets().batchUpdate(spreadsheetId=sid, body={'requests': [{'repeatCell': {
            'range': {'sheetId': tab_id, 'startRowIndex': 1, 'startColumnIndex': 0, 'endColumnIndex': 2},
            'cell': {'userEnteredFormat': {'numberFormat': {'type': 'DATE_TIME', 'pattern': DATE_FORMAT}}},
            'fields': 'userEnteredFormat.numberFormat'}}]}).execute()
    with open(cache_path, 'w', encoding='utf-8') as f:
        json.dump({'spreadsheet_id': sid}, f)
    return sid

def pending_values(db_path):
    """Flat rows for the 'readings' tab: one per measurement, oldest first, never blank/spacer rows."""
    con = sqlite3.connect(db_path)
    rows = con.execute("""SELECT id, measured_at, received_at, systolic, diastolic, map, pulse, unit, user_id, status
        FROM readings WHERE synced = 0 ORDER BY COALESCE(measured_at, received_at), id""").fetchall()
    con.close()
    rows.sort(key=lambda r: (_sort_key(r[1] or r[2]), r[0]))
    return [r[0] for r in rows], [row_to_values(r[1:]) for r in rows]

def _sort_key(s):
    try: return datetime.fromisoformat(s).astimezone().timestamp()
    except Exception: return 0

def sync_pending(db_path, sheets, sid, tab_id=None):
    ids, values = pending_values(db_path)
    if values:
        sheets.spreadsheets().values().append(spreadsheetId=sid, range='%s!A1' % SHEET_TAB,
            valueInputOption='USER_ENTERED', insertDataOption='INSERT_ROWS', body={'values': values}).execute()
        # out-of-order / retried rows are appended anyway, then the tab is re-sorted by measured_at ascending
        if tab_id is not None:
            sheets.spreadsheets().batchUpdate(spreadsheetId=sid, body={'requests': [{'sortRange': {
                'range': {'sheetId': tab_id, 'startRowIndex': 1},
                'sortSpecs': [{'dimensionIndex': 0, 'sortOrder': 'ASCENDING'}]}}]}).execute()
        con = sqlite3.connect(db_path)
        con.executemany('UPDATE readings SET synced = 1 WHERE id = ?', [(i,) for i in ids])
        con.commit(); con.close()
    return len(values)

# ---------- Google client (optional deps) ----------
def load_config():
    if not os.path.exists(CONFIG): return None
    with open(CONFIG, encoding='utf-8') as f:
        cfg = json.load(f)
    return cfg if cfg.get('enabled') else None

def build_services(cfg):
    from google.oauth2.credentials import Credentials
    from google.auth.transport.requests import Request
    from google_auth_oauthlib.flow import InstalledAppFlow
    from googleapiclient.discovery import build
    creds = Credentials.from_authorized_user_file(TOKEN, SCOPES) if os.path.exists(TOKEN) else None
    if not creds or not creds.valid:
        if creds and creds.expired and creds.refresh_token:
            creds.refresh(Request())
        else:
            flow = InstalledAppFlow.from_client_secrets_file(os.path.join(HERE, cfg['client_secret_file']), SCOPES)
            creds = flow.run_local_server(port=0)
        with open(TOKEN, 'w', encoding='utf-8') as f:
            f.write(creds.to_json())
    return build('drive', 'v3', credentials=creds), build('sheets', 'v4', credentials=creds)

def sync_now(db_path):
    cfg = load_config()
    if not cfg: return 0
    with _lock:
        drive, sheets = build_services(cfg)
        sid = find_or_create(drive, sheets)
        meta = sheets.spreadsheets().get(spreadsheetId=sid, fields='sheets.properties').execute()
        tab_id = next((t['properties']['sheetId'] for t in meta['sheets'] if t['properties']['title'] == SHEET_TAB), None)
        return sync_pending(db_path, sheets, sid, tab_id)

def sync_async(db_path):
    """Called after db_save; runs in a daemon thread so the UI never blocks. Failures are retried next time."""
    if not load_config(): return
    def run():
        try: sync_now(db_path)
        except Exception as e: print('Google Sheets sync ล้มเหลว (จะลองใหม่ครั้งหน้า):', e)
    threading.Thread(target=run, daemon=True).start()
