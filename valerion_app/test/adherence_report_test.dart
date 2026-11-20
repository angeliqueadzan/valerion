import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/model/adherence_report.dart';

void main() {
  group('AdherenceReport.fromJson', () {
    test('parses medications and rows', () {
      final report = AdherenceReport.fromJson({
        'from': '2026-11-10',
        'to': '2026-11-16',
        'medications': ['Aspirin', 'Bisoprolol'],
        'rows': {
          '2026-11-15': {'Aspirin': 'on_time', 'Bisoprolol': 'missed'},
          '2026-11-16': {'Aspirin': 'pending'},
        },
      });

      expect(report.from, '2026-11-10');
      expect(report.to, '2026-11-16');
      expect(report.medications, ['Aspirin', 'Bisoprolol']);
      expect(report.statusFor('2026-11-15', 'Aspirin'), 'on_time');
      expect(report.statusFor('2026-11-15', 'Bisoprolol'), 'missed');
      expect(report.statusFor('2026-11-16', 'Aspirin'), 'pending');
    });

    test('a cell with no row is "missing", never "missed"', () {
      final report = AdherenceReport.fromJson({
        'from': '2026-11-10',
        'to': '2026-11-16',
        'medications': ['Aspirin'],
        'rows': {
          '2026-11-15': {'Aspirin': 'on_time'},
        },
      });

      // Days before the medication was registered have no cell at all.
      expect(report.statusFor('2026-11-10', 'Aspirin'), 'missing');
      expect(report.statusFor('2026-11-15', 'UnknownMed'), 'missing');
    });

    test('empty report is safe', () {
      final report = AdherenceReport.fromJson({});

      expect(report.medications, isEmpty);
      expect(report.rows, isEmpty);
      expect(report.statusFor('2026-11-16', 'Aspirin'), 'missing');
    });
  });

  group('dates', () {
    test('week period yields 7 consecutive local dates', () {
      final report = AdherenceReport.fromJson(
          {'from': '2026-11-10', 'to': '2026-11-16'});

      final dates = report.dates;
      expect(dates, hasLength(7));
      expect(dates.first, '2026-11-10');
      expect(dates.last, '2026-11-16');
      expect(dates[1], '2026-11-11');
    });

    test('month period yields 30 rows', () {
      final report = AdherenceReport.fromJson(
          {'from': '2026-10-18', 'to': '2026-11-16'});

      expect(report.dates, hasLength(30));
      // Month boundary is crossed without gaps or duplicates.
      expect(report.dates[13], '2026-10-31');
      expect(report.dates[14], '2026-11-01');
    });

    test('falls back to the sorted row keys when from/to are absent', () {
      final report = AdherenceReport.fromJson({
        'rows': {
          '2026-11-16': {'Aspirin': 'pending'},
          '2026-11-14': {'Aspirin': 'on_time'},
        },
      });

      expect(report.dates, ['2026-11-14', '2026-11-16']);
    });
  });
}
