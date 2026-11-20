import 'package:intl/intl.dart';

/// FR-12 clinical report: a date × medication grid. Mirrors the backend
/// `AdherenceReport` (table, not chart — see `internal/model/medication.go`).
class AdherenceReport {
  final String from; // YYYY-MM-DD
  final String to;
  final List<String> medications;
  final Map<String, Map<String, String>> rows; // date -> medName -> status

  const AdherenceReport({
    required this.from,
    required this.to,
    required this.medications,
    required this.rows,
  });

  factory AdherenceReport.fromJson(Map<String, dynamic> json) {
    final meds = (json['medications'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    final rows = <String, Map<String, String>>{};
    final rawRows = (json['rows'] as Map?) ?? const {};
    rawRows.forEach((date, byMed) {
      final cells = <String, String>{};
      if (byMed is Map) {
        byMed.forEach((med, status) => cells[med.toString()] = status.toString());
      }
      rows[date.toString()] = cells;
    });
    return AdherenceReport(
      from: json['from']?.toString() ?? '',
      to: json['to']?.toString() ?? '',
      medications: meds,
      rows: rows,
    );
  }

  /// A missing cell means "no schedule for that day" (or the medication was
  /// added later) — never render it as a missed dose.
  String statusFor(String date, String med) => rows[date]?[med] ?? 'missing';

  /// Every date in the requested period, oldest first. The backend only emits
  /// rows for days that have slots; the grid needs the full period.
  List<String> get dates {
    final start = DateTime.tryParse(from);
    final end = DateTime.tryParse(to);
    if (start == null || end == null) {
      return rows.keys.toList()..sort();
    }
    final last = DateTime(end.year, end.month, end.day);
    final out = <String>[];
    for (var d = DateTime(start.year, start.month, start.day);
        !d.isAfter(last);
        d = DateTime(d.year, d.month, d.day + 1)) {
      out.add(DateFormat('yyyy-MM-dd').format(d));
    }
    return out;
  }
}
