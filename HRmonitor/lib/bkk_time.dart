/// Asia/Bangkok is UTC+7 all year (no DST), so a fixed offset is exact.
library;

const bkkOffset = Duration(hours: 7);

/// Wall-clock fields in Bangkok time (returned as a UTC DateTime holding BKK fields).
DateTime toBkk(DateTime t) => t.toUtc().add(bkkOffset);

String _p2(int v) => v.toString().padLeft(2, '0');
String _p3(int v) => v.toString().padLeft(3, '0');
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String fmtTime(DateTime t, {bool seconds = true}) {
  final b = toBkk(t);
  return seconds ? '${_p2(b.hour)}:${_p2(b.minute)}:${_p2(b.second)}' : '${_p2(b.hour)}:${_p2(b.minute)}';
}

String fmtDate(DateTime t) {
  final b = toBkk(t);
  return '${_p2(b.day)} ${_months[b.month - 1]} ${b.year}';
}

/// ISO-8601 with +07:00 offset, millisecond precision (CSV timestamps).
String isoBkk(DateTime t) {
  final b = toBkk(t);
  return '${b.year}-${_p2(b.month)}-${_p2(b.day)}T${_p2(b.hour)}:${_p2(b.minute)}:${_p2(b.second)}'
      '.${_p3(b.millisecond)}+07:00';
}

String fileStamp(DateTime t) {
  final b = toBkk(t);
  return '${b.year}${_p2(b.month)}${_p2(b.day)}_${_p2(b.hour)}${_p2(b.minute)}${_p2(b.second)}';
}
