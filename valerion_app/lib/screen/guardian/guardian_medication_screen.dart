import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../model/today_medication.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';
import '../../widget/suggest_field.dart';
import 'clinical_report_screen.dart';

/// Typing aid for "golongan obat"; the field stays free text (FR-09).
const _drugClassSuggestions = [
  'Beta blocker', 'ACE inhibitor', 'ARB', 'ARNI', 'Diuretik loop',
  'Diuretik tiazid', 'Antagonis aldosteron', 'SGLT2 inhibitor',
  'Antikoagulan', 'Antiplatelet', 'Statin', 'Antiaritmia', 'Nitrat',
  'Calcium channel blocker', 'Glikosida jantung', 'Antihipertensi',
  'Antidiabetes',
];

/// Short Indonesian labels for the fall-risk value shown on a schedule card.
const _fallRiskShort = {
  'low': 'Rendah',
  'medium': 'Sedang',
  'high': 'Tinggi',
};

/// Guardian-side medication management for ONE linked Heart Warrior (L7:
/// health data is managed exclusively by Guardian). Lists the HW's schedules
/// and adds new ones; the HW app only reads them and confirms doses.
///
/// [heartWarriorId] is passed explicitly on every call — a Guardian may have
/// up to 3 linked HWs, and the backend ownership-checks the id (D1 lesson),
/// so it is never inferred.
class GuardianMedicationScreen extends StatefulWidget {
  final String heartWarriorId;
  final String heartWarriorName;
  final ApiService? api;

  const GuardianMedicationScreen({
    super.key,
    required this.heartWarriorId,
    required this.heartWarriorName,
    this.api,
  });

  @override
  State<GuardianMedicationScreen> createState() =>
      _GuardianMedicationScreenState();
}

class _GuardianMedicationScreenState extends State<GuardianMedicationScreen> {
  late final ApiService _api = widget.api ?? ApiService();

  List<MedicationSchedule> _schedules = [];
  TodayMedicationStatus? _todayStatus;
  Map<String, TodayDose> _todayBySlot = const {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final schedFuture =
          _api.get('/medications?heart_warrior_id=${widget.heartWarriorId}');
      final todayFuture = _api
          .get('/medications/today?heart_warrior_id=${widget.heartWarriorId}')
          .then<TodayMedicationStatus?>(TodayMedicationStatus.fromJson)
          .catchError((_) => null);

      final resp = await schedFuture;
      final today = await todayFuture;
      final list = resp['data'] as List? ?? [];
      _schedules = list
          .map((e) => MedicationSchedule.fromJson(e as Map<String, dynamic>))
          .toList();
      _todayStatus = today;
      if (today != null) {
        final bySlot = <String, TodayDose>{};
        for (final slot in today.slots) {
          final hhmm = DateFormat('HH:mm').format(slot.slotAt);
          bySlot['${slot.scheduleId}|$hhmm'] = slot;
        }
        _todayBySlot = bySlot;
      } else {
        _todayBySlot = const {};
      }
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Gagal memuat jadwal obat.';
    }
    if (mounted) setState(() => _loading = false);
  }

  /// Add ([existing] null) or edit one schedule, then reload on success.
  Future<void> _openForm({MedicationSchedule? existing}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _MedicationFormScreen(
          heartWarriorId: widget.heartWarriorId,
          existing: existing,
        ),
      ),
    );
    if (saved == true && mounted) await _fetch();
  }

  Future<void> _confirmDelete(MedicationSchedule s) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text('Hapus ${s.medicationName}?',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        // The backend cascades adherence records with the schedule, so the
        // Guardian must know the history goes too before confirming.
        content: const Text(
          'Pengingat obat ini akan berhenti dan riwayat kepatuhan minumnya '
          'ikut terhapus. Tindakan ini tidak bisa dibatalkan.',
          style: TextStyle(fontSize: 16),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('BATAL')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.coralRed),
            child: const Text('HAPUS'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _api.delete('/medications/${s.id}');
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message.isNotEmpty ? e.message : 'Gagal menghapus obat.'),
          backgroundColor: ValerionTheme.coralRed,
        ),
      );
    }
    // Reload either way: on a 404 the row is already gone server-side.
    if (mounted) await _fetch();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(
        title: Text('Obat ${widget.heartWarriorName}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ClinicalReportScreen(
                heartWarriorId: widget.heartWarriorId,
                heartWarriorName: widget.heartWarriorName,
              ),
            )),
            child: const Text('Laporan',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(onRefresh: _fetch, child: _buildList()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: PrimaryGradientButton(
                label: 'TAMBAH OBAT',
                height: 64,
                onPressed: _openForm,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    if (_loading && _schedules.isEmpty) {
      return const Center(
          child: CircularProgressIndicator(color: ValerionTheme.refTeal));
    }
    if (_error != null && _schedules.isEmpty) {
      return _message(_error!, color: ValerionTheme.coralRedDark);
    }
    if (_schedules.isEmpty) {
      return _message(
          'Belum ada jadwal obat.\nTekan "TAMBAH OBAT" untuk menambahkan.');
    }
    final today = _todayStatus;
    final showSummary = today != null && !today.isEmpty;
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _schedules.length + (showSummary ? 1 : 0),
      itemBuilder: (_, i) {
        if (showSummary && i == 0) {
          return _TodaySummaryStrip(
            status: today,
            onOpenReport: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ClinicalReportScreen(
                heartWarriorId: widget.heartWarriorId,
                heartWarriorName: widget.heartWarriorName,
              ),
            )),
          );
        }
        final idx = showSummary ? i - 1 : i;
        final schedule = _schedules[idx];
        return _ScheduleCard(
          schedule: schedule,
          todayBySlot: _todayBySlot,
          onEdit: () => _openForm(existing: schedule),
          onDelete: () => _confirmDelete(schedule),
        );
      },
    );
  }

  // ListView (not Center) so pull-to-refresh still works on an empty state.
  Widget _message(String text, {Color color = ValerionTheme.mutedText}) {
    return ListView(
      children: [
        const SizedBox(height: 120),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: color)),
        ),
      ],
    );
  }
}

class _TodaySummaryStrip extends StatelessWidget {
  final TodayMedicationStatus status;
  final VoidCallback onOpenReport;
  const _TodaySummaryStrip({required this.status, required this.onOpenReport});

  @override
  Widget build(BuildContext context) {
    final allDone = status.pending == 0 && status.missed == 0;
    final accent = status.missed > 0
        ? ValerionTheme.coralRed
        : allDone
            ? ValerionTheme.sageGreen
            : ValerionTheme.refTeal;
    final label = status.missed > 0
        ? 'Hari ini: ${status.taken}/${status.total} diminum (${status.missed} terlewat)'
        : allDone
            ? 'Hari ini: semua ${status.total} dosis sudah diminum'
            : 'Hari ini: ${status.taken} dari ${status.total} dosis sudah diminum';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(
            allDone
                ? Icons.check_circle_rounded
                : status.missed > 0
                    ? Icons.warning_amber_rounded
                    : Icons.medication_rounded,
            color: accent,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ValerionTheme.darkText,
              ),
            ),
          ),
          TextButton(
            onPressed: onOpenReport,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('Laporan',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  final MedicationSchedule schedule;
  final Map<String, TodayDose> todayBySlot;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _ScheduleCard({
    required this.schedule,
    required this.todayBySlot,
    required this.onEdit,
    required this.onDelete,
  });

  Widget _slotChip(String hhmm) {
    final dose = todayBySlot['${schedule.id}|$hhmm'];
    final (IconData? icon, Color fg, Color bg, String suffix) =
        switch (dose?.status) {
      'on_time' => (
          Icons.check_circle,
          ValerionTheme.refLeafDeep,
          ValerionTheme.sageGreen.withValues(alpha: 0.14),
          ' • Diminum',
        ),
      'late' => (
          Icons.access_time_filled,
          const Color(0xFF92400E),
          ValerionTheme.warningYellow.withValues(alpha: 0.18),
          ' • Diminum (telat)',
        ),
      'missed' => (
          Icons.cancel,
          ValerionTheme.coralRedDark,
          ValerionTheme.coralRed.withValues(alpha: 0.12),
          ' • Terlewat',
        ),
      'pending' => (
          Icons.schedule,
          ValerionTheme.refTeal,
          ValerionTheme.refTeal.withValues(alpha: 0.10),
          ' • Belum diminum',
        ),
      _ => (
          null,
          ValerionTheme.refTeal,
          ValerionTheme.refTeal.withValues(alpha: 0.10),
          '',
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
          ],
          Text(
            '$hhmm$suffix',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(schedule.medicationName,
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: ValerionTheme.darkText)),
          const SizedBox(height: 4),
          Text('${schedule.dose} • ${schedule.mealTimingLabel}',
              style: const TextStyle(
                  fontSize: 16, color: ValerionTheme.mutedText)),
          if (schedule.drugClass != null && schedule.drugClass!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Golongan: ${schedule.drugClass}',
                  style: const TextStyle(
                      fontSize: 15, color: ValerionTheme.mutedText)),
            ),
          if (schedule.fallRiskLevel != 'none')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                  'Risiko jatuh: ${_fallRiskShort[schedule.fallRiskLevel] ?? schedule.fallRiskLevel}',
                  style: const TextStyle(
                      fontSize: 15, color: ValerionTheme.coralRedDark)),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: schedule.times.map(_slotChip).toList(),
          ),
          const SizedBox(height: 12),
          // Labelled text buttons, not bare icons: clearer targets and no
          // guessing what a pencil/bin glyph does.
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('UBAH', style: TextStyle(fontSize: 16)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ValerionTheme.refTeal,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('HAPUS', style: TextStyle(fontSize: 16)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ValerionTheme.coralRedDark,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Add form when [existing] is null, edit form (pre-filled) otherwise.
class _MedicationFormScreen extends StatefulWidget {
  final String heartWarriorId;
  final MedicationSchedule? existing;
  const _MedicationFormScreen({required this.heartWarriorId, this.existing});

  @override
  State<_MedicationFormScreen> createState() => _MedicationFormScreenState();
}

class _MedicationFormScreenState extends State<_MedicationFormScreen> {
  final _api = ApiService();
  final _nameController = TextEditingController();
  final _doseController = TextEditingController();
  final _drugClassController = TextEditingController();

  // Values must match the backend's `oneof` binding on meal_timing.
  static const _mealOptions = {
    'before_meal': 'Sebelum makan',
    'after_meal': 'Sesudah makan',
    'with_meal': 'Bersama makan',
    'anytime': 'Kapan saja',
  };
  String _mealTiming = 'after_meal';

  // Must match the backend's `oneof` binding on fall_risk_level (FR-09).
  static const _fallRiskOptions = {
    'none': 'Tidak ada risiko khusus',
    'low': 'Rendah',
    'medium': 'Sedang',
    'high': 'Tinggi',
  };
  String _fallRiskLevel = 'none';

  /// "HH:MM" 24h, kept sorted and unique. Built only from the time picker,
  /// so the format the backend's slot math parses is guaranteed.
  final List<String> _times = [];

  bool _submitting = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing == null) return;
    _nameController.text = existing.medicationName;
    _doseController.text = existing.dose;
    _drugClassController.text = existing.drugClass ?? '';
    if (_fallRiskOptions.containsKey(existing.fallRiskLevel)) {
      _fallRiskLevel = existing.fallRiskLevel;
    }
    if (_mealOptions.containsKey(existing.mealTiming)) {
      _mealTiming = existing.mealTiming;
    }
    _times
      ..addAll(existing.times.toSet())
      ..sort();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _doseController.dispose();
    _drugClassController.dispose();
    super.dispose();
  }

  Future<void> _addTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
      helpText: 'PILIH JAM MINUM OBAT',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return;
    final hhmm = '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    if (_times.contains(hhmm)) return;
    setState(() {
      _times.add(hhmm);
      _times.sort(); // zero-padded, so lexical order == chronological order
    });
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    final dose = _doseController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Nama obat wajib diisi.');
      return;
    }
    if (dose.isEmpty) {
      setState(() => _error = 'Dosis wajib diisi.');
      return;
    }
    if (_times.isEmpty) {
      setState(() => _error = 'Tambahkan minimal satu jam minum obat.');
      return;
    }
    final drugClass = _drugClassController.text.trim();
    if (drugClass.runes.length > 60) {
      setState(() => _error = 'Golongan obat maksimal 60 karakter.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final body = {
        'medication_name': name,
        'dose': dose,
        'times': _times,
        'meal_timing': _mealTiming,
        'fall_risk_level': _fallRiskLevel,
        // Full replace: sending null clears a previously stored value.
        'drug_class': drugClass.isEmpty ? null : drugClass,
      };
      if (_isEdit) {
        // No heart_warrior_id: the schedule ID identifies the patient and
        // the backend only matches schedules of this Guardian's own HWs.
        await _api.put('/medications/${widget.existing!.id}', body);
      } else {
        await _api.post(
            '/medications?heart_warrior_id=${widget.heartWarriorId}', body);
      }
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on ApiException catch (e) {
      _error = e.message.isNotEmpty ? e.message : 'Gagal menyimpan obat.';
    } catch (_) {
      _error = 'Gagal terhubung ke server. Periksa koneksi Anda.';
    }
    if (mounted) setState(() => _submitting = false);
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: ValerionTheme.darkText)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(title: Text(_isEdit ? 'Ubah Obat' : 'Tambah Obat')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Nama Obat'),
                    TextField(
                      controller: _nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: ValerionTheme.neumorphicInput(
                          hintText: 'Contoh: Bisoprolol'),
                    ),
                    const SizedBox(height: 20),
                    _label('Dosis'),
                    TextField(
                      controller: _doseController,
                      decoration: ValerionTheme.neumorphicInput(
                          hintText: 'Contoh: 1 tablet 5 mg'),
                    ),
                    const SizedBox(height: 20),
                    _label('Golongan Obat (opsional)'),
                    SuggestField(
                      controller: _drugClassController,
                      suggestions: _drugClassSuggestions,
                      hintText: 'Contoh: antihipertensi',
                      maxLength: 60,
                    ),
                    const SizedBox(height: 8),
                    _label('Aturan Minum'),
                    Container(
                      decoration: BoxDecoration(
                        color: ValerionTheme.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _mealTiming,
                          isExpanded: true,
                          items: _mealOptions.entries
                              .map((e) => DropdownMenuItem(
                                  value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _mealTiming = v ?? _mealTiming),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    _label('Risiko Jatuh'),
                    Container(
                      decoration: BoxDecoration(
                        color: ValerionTheme.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _fallRiskLevel,
                          isExpanded: true,
                          items: _fallRiskOptions.entries
                              .map((e) => DropdownMenuItem(
                                  value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) => setState(
                              () => _fallRiskLevel = v ?? _fallRiskLevel),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    _label('Jam Minum Obat'),
                    if (_times.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _times
                            .map((t) => Chip(
                                  label: Text(t,
                                      style: const TextStyle(fontSize: 16)),
                                  onDeleted: () =>
                                      setState(() => _times.remove(t)),
                                  backgroundColor: ValerionTheme.refTeal
                                      .withValues(alpha: 0.1),
                                ))
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                    ],
                    NeumorphicButton(
                      onTap: _addTime,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_alarm, color: ValerionTheme.refTeal),
                          SizedBox(width: 8),
                          Text('Tambah Jam',
                              style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: ValerionTheme.refTeal)),
                        ],
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!,
                          style: const TextStyle(
                              color: ValerionTheme.coralRedDark, fontSize: 14)),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: PrimaryGradientButton(
                label: _submitting
                    ? 'MENYIMPAN...'
                    : (_isEdit ? 'SIMPAN PERUBAHAN' : 'SIMPAN OBAT'),
                height: 64,
                onPressed: _submitting ? null : _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
