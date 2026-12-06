/// Export bundle: readings CSV, summary CSV, alerts CSV, optionally zipped (archive, MIT).
library;

import 'package:archive/archive.dart';

import 'hr_db.dart';
import 'hr_summary.dart';

/// The three export files, by name (readings, summary, alerts).
Map<String, List<int>> buildExportFiles(String base, List<List<Object?>> rows, List<List<Object?>> alerts,
    Summary summary, DateTime start, DateTime end,
    {required String filter, required String source, required String generatedAt}) {
  return {
    '$base.csv': buildCsvBytes(exportColumns, rows),
    '${base}_summary.csv':
        buildSummaryCsvBytes(summary, start, end, filter: filter, source: source, generatedAt: generatedAt),
    '${base}_alerts.csv': buildCsvBytes(alertColumns, alerts),
  };
}

List<int> buildExportZip(Map<String, List<int>> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return ZipEncoder().encodeBytes(a);
}
