import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../config/theme.dart';
import '../../model/adherence_report.dart';
import '../../provider/medication_provider.dart';
import '../../service/api_service.dart';
import 'guardian_medication_screen.dart';

/// FR-12 Laporan Klinis: one screen for both roles. A Guardian passes the
/// selected Heart Warrior; a Heart Warrior passes nothing and reads its own
/// report (the backend decides from the JWT role).
///
/// PERIOD SEMANTICS (item 6, audit M-8 — documented, behaviour unchanged):
/// the "Bulan" segment maps to period=month, which the backend implements as
/// a ROLLING 30-DAY window ending today — NOT the calendar month. The label
/// "bulan ini" in the summary reads as "30 hari terakhir" semantically. See
/// docs/revisi-naskah-ta.md §Dokumentasi periode Laporan Klinis.
class ClinicalReportScreen extends StatefulWidget {
  final String? heartWarriorId;
  final String? heartWarriorName;

  const ClinicalReportScreen({
    super.key,
    this.heartWarriorId,
    this.heartWarriorName,
  });

  @override
  State<ClinicalReportScreen> createState() => _ClinicalReportScreenState();
}

class _ClinicalReportScreenState extends State<ClinicalReportScreen> {
  String _period = 'week';
  AdherenceReport? _report;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await context
          .read<MedicationProvider>()
          .fetchReport(heartWarriorId: widget.heartWarriorId, period: _period);
      if (!mounted) return;
      setState(() {
        _report = report;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 403
            ? 'Anda tidak memiliki akses ke laporan Heart Warrior ini.'
            : 'Gagal memuat laporan.';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat laporan.';
        _loading = false;
      });
    }
  }

  void _setPeriod(String period) {
    if (period == _period) return;
    setState(() => _period = period);
    _load();
  }

  /// Denominator excludes pending and missing cells: a dose that is not due
  /// yet must not lower today's figure. A cell can collapse several doses into
  /// the worst status (backend rule), which is what the grid shows too.
  ({int taken, int considered}) _compliance(AdherenceReport report) {
    var taken = 0;
    var considered = 0;
    for (final date in report.dates) {
      for (final med in report.medications) {
        final status = report.statusFor(date, med);
        if (status == 'missing' || status == 'pending') continue;
        considered++;
        if (status == 'on_time' || status == 'late') taken++;
      }
    }
    return (taken: taken, considered: considered);
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.heartWarriorName;
    final title =
        name == null || name.isEmpty ? 'Laporan Klinis' : 'Laporan Klinis — $name';

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(
        backgroundColor: ValerionTheme.deepTeal,
        foregroundColor: Colors.white,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Column(
          children: [
            _buildPeriodSelector(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodSelector() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'week', label: Text('Minggu')),
          ButtonSegment(value: 'month', label: Text('Bulan')),
        ],
        selected: {_period},
        onSelectionChanged: (selection) => _setPeriod(selection.first),
        style: ButtonStyle(
          textStyle: const WidgetStatePropertyAll(TextStyle(
              fontSize: 16, fontWeight: FontWeight.w600)),
          minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
          child: CircularProgressIndicator(color: ValerionTheme.deepTeal));
    }
    final report = _report;
    if (_error != null || report == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error ?? 'Gagal memuat laporan.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, color: ValerionTheme.coralRedDark)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba lagi'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _buildSummaryCard(report),
        const SizedBox(height: 16),
        if (report.medications.isEmpty)
          _buildEmptyState()
        else ...[
          _buildGrid(report),
          const SizedBox(height: 16),
          _buildLegend(),
        ],
      ],
    );
  }

  Widget _buildSummaryCard(AdherenceReport report) {
    final c = _compliance(report);
    final percent =
        c.considered == 0 ? null : ((c.taken * 100) / c.considered).round();
    final label = _period == 'week' ? 'minggu ini' : 'bulan ini';

    String text;
    if (c.considered == 0) {
      text = 'Belum ada dosis yang jatuh tempo $label.';
    } else if (percent == null) {
      text = 'Belum ada dosis yang jatuh tempo $label.';
    } else {
      text = 'Kepatuhan $label: ${c.taken} dari ${c.considered} dosis ($percent%)';
    }

    final accent = percent == null
        ? ValerionTheme.mutedText
        : (percent >= 80 ? ValerionTheme.sageGreen : ValerionTheme.warningYellow);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Row(
        children: [
          Icon(Icons.assessment_outlined, color: accent, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: ValerionTheme.darkText)),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final guardian = widget.heartWarriorId != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Column(
        children: [
          const Icon(Icons.medication_outlined,
              size: 40, color: ValerionTheme.mutedText),
          const SizedBox(height: 12),
          const Text('Belum ada jadwal obat',
              style: TextStyle(
                  fontSize: 16, color: ValerionTheme.mutedText)),
          if (guardian) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => GuardianMedicationScreen(
                  heartWarriorId: widget.heartWarriorId!,
                  heartWarriorName: widget.heartWarriorName ?? 'Heart Warrior',
                ),
              )),
              icon: const Icon(Icons.edit_calendar_outlined),
              label: const Text('Kelola Jadwal Obat'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGrid(AdherenceReport report) {
    final dates = report.dates;
    return Container(
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 64,
            dataRowMinHeight: 48,
            dataRowMaxHeight: 56,
            horizontalMargin: 12,
            columnSpacing: 10,
            headingTextStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: ValerionTheme.darkText),
            dataTextStyle: const TextStyle(
                fontSize: 14, color: ValerionTheme.darkText),
            columns: [
              const DataColumn(label: Text('Tanggal')),
              for (final med in report.medications)
                DataColumn(
                  label: Tooltip(
                    message: med,
                    child: SizedBox(
                      width: 92,
                      child: Text(med,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
            rows: [
              for (final date in dates)
                DataRow(
                  cells: [
                    DataCell(Text(DateFormat('dd/MM')
                        .format(DateTime.parse(date)))),
                    for (final med in report.medications)
                      DataCell(_buildCell(report, date, med)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCell(AdherenceReport report, String date, String med) {
    final status = report.statusFor(date, med);
    final (IconData? icon, Color color, String label) = switch (status) {
      'on_time' => (Icons.check_circle, ValerionTheme.sageGreen, 'Diminum'),
      'late' => (Icons.access_time_filled, ValerionTheme.warningYellow, 'Terlambat'),
      'missed' => (Icons.cancel, ValerionTheme.coralRed, 'Terlewat'),
      'pending' => (Icons.circle, ValerionTheme.mutedText, 'Belum waktunya'),
      _ => (null, Colors.transparent, ''), // missing: nothing scheduled
    };
    if (icon == null) return const SizedBox(width: 92, height: 32);
    return Tooltip(
      message: '$med · ${DateFormat('dd/MM').format(DateTime.parse(date))} · $label',
      child: SizedBox(
        width: 92,
        height: 32,
        child: Center(
          child: Icon(icon,
              size: status == 'pending' ? 10 : 22, color: color),
        ),
      ),
    );
  }

  Widget _buildLegend() {
    final items = <(IconData, Color, String)>[
      (Icons.check_circle, ValerionTheme.sageGreen, 'Diminum'),
      (Icons.access_time_filled, ValerionTheme.warningYellow, 'Terlambat'),
      (Icons.cancel, ValerionTheme.coralRed, 'Terlewat'),
      (Icons.circle, ValerionTheme.mutedText, 'Belum waktunya'),
    ];
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        for (final (icon, color, label) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: icon == Icons.circle ? 10 : 18, color: color),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(
                      fontSize: 14, color: ValerionTheme.mutedText)),
            ],
          ),
      ],
    );
  }
}
