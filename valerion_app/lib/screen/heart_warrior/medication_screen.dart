import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../provider/medication_provider.dart';
import '../guardian/clinical_report_screen.dart';
import 'medication_reminder_overlay.dart';

/// Heart Warrior medication view. The HW can ONLY confirm doses — there is no
/// add/edit UI here; all schedules are created by the Guardian
/// (AGENTS.md <medalert>). Zero AI in this module.
class MedicationScreen extends StatefulWidget {
  const MedicationScreen({super.key});

  @override
  State<MedicationScreen> createState() => _MedicationScreenState();
}

class _MedicationScreenState extends State<MedicationScreen> {
  /// Local-only reminder trigger (no FCM yet — docs/FCM_STATUS.md). Shown at
  /// most once per screen lifetime: a schedule due within ±60 min wins,
  /// otherwise the first schedule of the day. LEWATI/NANTI only dismisses.
  static const _reminderWindow = Duration(minutes: 60);
  bool _reminderShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final provider = context.read<MedicationProvider>();
      await provider.fetchSchedules();
      if (!mounted || _reminderShown) return;
      final due = _findDueSchedule(provider.schedules);
      if (due == null) return;
      _reminderShown = true;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MedicationReminderOverlay(
            schedule: due,
            onTaken: () {
              Navigator.of(context).pop();
              _confirmDose(due);
            },
            onSnooze: () => Navigator.of(context).pop(),
          ),
        ),
      );
    });
  }

  /// O(n) over today's schedules (n is tiny — a handful of daily doses).
  MedicationSchedule? _findDueSchedule(List<MedicationSchedule> schedules) {
    if (schedules.isEmpty) return null;
    final now = DateTime.now();
    for (final s in schedules) {
      for (final t in s.times) {
        final parts = t.split(':');
        if (parts.length != 2) continue;
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h == null || m == null) continue;
        final doseTime = DateTime(now.year, now.month, now.day, h, m);
        if ((now.difference(doseTime).abs()) <= _reminderWindow) return s;
      }
    }
    return schedules.first;
  }

  Future<void> _confirmDose(MedicationSchedule s) async {
    final provider = context.read<MedicationProvider>();
    final record = await provider.recordAdherence(s.id);
    if (!mounted) return;
    // S-8: a null record means the POST failed (ApiException caught inside
    // the provider). Returning silently here lets the HW believe the dose
    // was recorded when it was not — adherence data loss without feedback.
    // Retrying is safe: the newest confirmation per slot wins on read
    // (backend adherence_derive.go).
    if (record == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Dosis TIDAK tercatat. Periksa koneksi, lalu tekan SUDAH DIMINUM lagi.'),
          backgroundColor: ValerionTheme.coralRed,
        ),
      );
      return;
    }

    if (record.status == 'late') {
      final instr = await provider.adherenceInstruction(s.id);
      if (!mounted) return;
      final action = instr['action'] as String? ?? '';
      final message = instr['message'] as String? ?? '';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: Text(action == 'skip' ? 'Lewati Dosis Ini' : 'Minum Sekarang',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          content: Text(message, style: const TextStyle(fontSize: 16)),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('MENGERTI'),
            ),
          ],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tercatat: tepat waktu.'),
          backgroundColor: ValerionTheme.sageGreen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MedicationProvider>();

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(
        title: const Text('Obat Saya'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const ClinicalReportScreen())),
            child: const Text('Laporan',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white)),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: provider.fetchSchedules,
        child: Builder(
          builder: (_) {
            if (provider.loading && provider.schedules.isEmpty) {
              return const Center(
                  child:
                      CircularProgressIndicator(color: ValerionTheme.deepTeal));
            }
            if (provider.error != null && provider.schedules.isEmpty) {
              return ListView(
                children: [
                  const SizedBox(height: 120),
                  Center(
                      child: Text(provider.error!,
                          style: const TextStyle(
                              color: ValerionTheme.coralRedDark, fontSize: 16))),
                ],
              );
            }
            if (provider.schedules.isEmpty) {
              return ListView(
                children: const [
                  SizedBox(height: 120),
                  Center(
                    child: Text(
                        'Belum ada jadwal obat.\nGuardian Anda yang menambahkannya.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 16, color: ValerionTheme.mutedText)),
                  ),
                ],
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: provider.schedules.length,
              itemBuilder: (_, i) => _MedCard(
                schedule: provider.schedules[i],
                onConfirm: () => _confirmDose(provider.schedules[i]),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MedCard extends StatelessWidget {
  final MedicationSchedule schedule;
  final VoidCallback onConfirm;
  const _MedCard({required this.schedule, required this.onConfirm});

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
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: schedule.times
                .map((t) => Chip(
                      label: Text(t, style: const TextStyle(fontSize: 15)),
                      backgroundColor:
                          ValerionTheme.deepTeal.withValues(alpha: 0.1),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onConfirm,
              icon: const Icon(Icons.check),
              label: const Text('SUDAH DIMINUM',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.sageGreen,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
