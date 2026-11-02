/**
 * Apps Script fallback for Google Sheets sync (used by Pythonista, which has no OAuth library).
 * Bind this script to the spreadsheet named exactly "Omron HEM-7600T BP Readings"
 * (Extensions > Apps Script), set Script property TOKEN to a random secret,
 * Deploy > New deployment > Web app (Execute as: Me, Access: Anyone), then put the /exec URL into
 * SHEETS_WEBAPP_URL and the secret into SHEETS_TOKEN in omron_bp_pythonista.py. Never commit them.
 *
 * POST JSON (what omron_bp_pythonista.sheets_payload sends):
 *   {"token": "...", "measured_at": "2026-11-02T22:51:00+07:00", "received_at": "...", "systolic": 120,
 *    "diastolic": 80, "map": 93, "pulse": 72, "unit": "mmHg", "user_id": 1, "status": 0, "status_text": ""}
 * or a batch: {"token": "...", "rows": [[measured, received, sys, dia, map, pulse, unit, user_id, status, status_text], ...]}
 * Dates (ISO 8601 or "dd/mm/yyyy hh:mm:ss") are written as real dates (USER_ENTERED-equivalent),
 * shown with the dd/mm/yyyy hh:mm:ss number format. Rows stay flat and oldest-first (sorted after append).
 */
var SHEET_NAME = 'Omron HEM-7600T BP Readings';
var TAB = 'readings';
var SUMMARY_TAB = 'daily_summary';
var HEADER = ['วันที่และเวลาที่วัด', 'received_at', 'systolic', 'diastolic', 'map', 'pulse', 'unit', 'user_id', 'status', 'status_text'];
var SUMMARY_QUERY = "=QUERY(readings!A:J, \"select toDate(A), count(C), avg(C), avg(D), avg(F) where A is not null group by toDate(A) order by toDate(A) label toDate(A) 'วันที่', count(C) 'ครั้ง', avg(C) 'SY เฉลี่ย', avg(D) 'DI เฉลี่ย', avg(F) 'HR เฉลี่ย'\", 1)";  // same as Windows/sheets_sync.py

function json_(o) { return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON); }

// USER_ENTERED equivalent: "dd/mm/yyyy hh:mm:ss" -> Date, numeric strings -> numbers.
function cell_(v) {
  var m = /^(\d{2})\/(\d{2})\/(\d{4}) (\d{2}):(\d{2}):(\d{2})$/.exec(String(v));
  if (m) return new Date(+m[3], +m[2] - 1, +m[1], +m[4], +m[5], +m[6]);
  if (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/.test(String(v))) return new Date(v);
  if (v !== '' && v !== null && !isNaN(Number(v))) return Number(v);
  return v === null ? '' : v;
}

function setup_(ss) {
  var sh = ss.getSheetByName(TAB) || ss.insertSheet(TAB, 0);
  if (sh.getLastRow() === 0) {
    sh.appendRow(HEADER);
    sh.setFrozenRows(1);
    sh.getRange('A:B').setNumberFormat('dd/mm/yyyy hh:mm:ss');
  }
  if (!ss.getSheetByName(SUMMARY_TAB)) ss.insertSheet(SUMMARY_TAB).getRange('A1').setFormula(SUMMARY_QUERY);
  return sh;
}

function doPost(e) {
  var body = JSON.parse(e.postData.contents || '{}');
  if (body.token !== PropertiesService.getScriptProperties().getProperty('TOKEN')) return json_({ok: false, error: 'unauthorized'});
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  if (ss.getName() !== SHEET_NAME) return json_({ok: false, error: 'bound to wrong spreadsheet'});
  var rows = body.rows || (body.systolic !== undefined ? [[body.measured_at || body.received_at, body.received_at,
    body.systolic, body.diastolic, body.map, body.pulse, body.unit, body.user_id, body.status, body.status_text]] : []);
  rows = rows.filter(function (r) { return r && r.length === HEADER.length && r[0] !== '' && r[0] !== null; });
  if (!rows.length) return json_({ok: true, appended: 0});
  var lock = LockService.getScriptLock(); lock.waitLock(20000);
  try {
    var sh = setup_(ss);
    var start = sh.getLastRow() + 1;
    var range = sh.getRange(start, 1, rows.length, HEADER.length);
    range.setValues(rows.map(function (r) { return r.map(cell_); }));
    if (start > 2) sh.getRange(2, 1, sh.getLastRow() - 1, HEADER.length).sort({column: 1, ascending: true});
    return json_({ok: true, appended: rows.length});
  } finally { lock.releaseLock(); }
}
