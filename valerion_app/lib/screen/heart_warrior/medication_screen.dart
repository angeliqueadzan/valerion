import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../model/today_medication.dart';
import '../../provider/medication_provider.dart';
import '../../service/medication_reminder_service.dart';
import '../../widget/ios_widgets.dart';
import '../guardian/clinical_report_screen.dart';
import 'dose_reminder.dart';

/// Heart Warrior medication view. The HW can ONLY confirm doses — there is no
/// add/edit UI here; all schedules are created by the Guardian
/// (AGENTS.md <medalert>). Zero AI in this module.
class MedicationScreen extends StatefulWidget {
  const MedicationScreen({super.key});

  @override
  State<MedicationScreen> createState() => _MedicationScreenState();
}

class _MedicationScreenState extends State<MedicationScreen> {
  final _watcher = GlobalKey<DoseReminderWatcherState>();
  TodayMedicationStatus? _today;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<MedicationProvider>().fetchSchedules();
    });
  }

  Future<void> _refresh() async {
    await context.read<MedicationProvider>().fetchSchedules();
    await _watcher.currentState?.check();
  }

  Future<void> _confirm(MedicationSchedule s, DateTime? slotAt) async {
    final ok = await confirmDose(context, s, slotAt: slotAt);
    if (ok && slotAt != null) {
      await MedicationReminderService.markHandled(s.id, slotAt);
    }
    await _watcher.currentState?.check();
  }

  /// Today's slot of [scheduleId] closest to now: the dose its card confirms.
  TodayDose? _cardDose(String scheduleId) {
    final now = DateTime.now();
    TodayDose? best;
    for (final d in _today?.slots ?? const <TodayDose>[]) {
      if (d.scheduleId != scheduleId) continue;
      if (best == null ||
          now.difference(d.slotAt).abs() < now.difference(best.slotAt).abs()) {
        best = d;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MedicationProvider>();

    return DoseReminderWatcher(
      key: _watcher,
      onToday: (today) => setState(() => _today = today),
      child: Scaffold(
        backgroundColor: ValerionTheme.softWhite,
        appBar: AppBar(
          title: const Text('Obat Saya'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const ClinicalReportScreen())),
              child: const Text('Laporan',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: Builder(
            builder: (_) {
              if (provider.loading && provider.schedules.isEmpty) {
                return const Center(
                    child: CircularProgressIndicator(
                        color: ValerionTheme.refTeal));
              }
              if (provider.error != null && provider.schedules.isEmpty) {
                return ListView(
                  children: [
                    const SizedBox(height: 120),
                    Center(
                        child: Text(provider.error!,
                            style: const TextStyle(
                                color: ValerionTheme.coralRedDark,
                                fontSize: 16))),
                  ],
                );
              }
              if (provider.schedules.isEmpty) {
                return ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  children: const [
                    SizedBox(height: 120),
                    Center(
                      child: TintedIcon(
                        icon: Icons.medication_outlined,
                        color: ValerionTheme.refTeal,
                        size: 96,
                        iconSize: 52,
                      ),
                    ),
                    SizedBox(height: 20),
                    Text('Belum ada jadwal obat',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: ValerionTheme.darkText)),
                    SizedBox(height: 8),
                    Text('Guardian Anda yang menambahkannya.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 19, color: ValerionTheme.mutedText)),
                  ],
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: provider.schedules.length,
                itemBuilder: (_, i) {
                  final schedule = provider.schedules[i];
                  final dose = _cardDose(schedule.id);
                  return _MedCard(
                    schedule: schedule,
                    onConfirm: dose?.isConfirmed ?? false
                        ? null
                        : () => _confirm(schedule, dose?.slotAt),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MedCard extends StatelessWidget {
  final MedicationSchedule schedule;

  /// Null once the current dose is recorded: the button is then disabled.
  final VoidCallback? onConfirm;
  const _MedCard({required this.schedule, required this.onConfirm});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(24),
        border: ValerionTheme.cardBorder,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const TintedIcon(
                icon: Icons.medication_rounded,
                color: ValerionTheme.refTeal,
                size: 56,
                iconSize: 30,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(schedule.medicationName,
                        style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 2),
                    Text('${schedule.dose} • ${schedule.mealTimingLabel}',
                        style: const TextStyle(
                            fontSize: 18, color: ValerionTheme.mutedText)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: schedule.times
                .map((t) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: ValerionTheme.refTeal.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(t,
                          style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: ValerionTheme.refTeal)),
                    ))
                .toList(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onConfirm,
              icon: const Icon(Icons.check_circle_rounded, size: 28),
              label:
                  Text(onConfirm == null ? 'SUDAH TERCATAT' : 'SUDAH DIMINUM'),
              style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.refLeafDeep,
                minimumSize: const Size(64, 64),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
