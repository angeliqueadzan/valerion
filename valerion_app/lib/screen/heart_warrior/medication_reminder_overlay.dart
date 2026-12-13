import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../widget/ios_widgets.dart';

/// Full-screen medication reminder: a large tinted bell, the medicine name and
/// dose on one card, and two stacked full-width actions.
///
/// Local-only trigger (no FCM — see docs/FCM_STATUS.md): the caller decides
/// when to push this route. [onTaken] confirms the dose via the existing
/// adherence endpoint; [onSnooze] closes and asks for another reminder in 10
/// minutes (at most 3); nothing is recorded — the backend has no skip endpoint.
class MedicationReminderOverlay extends StatelessWidget {
  final MedicationSchedule schedule;
  final VoidCallback onTaken;
  final VoidCallback onSnooze;

  const MedicationReminderOverlay({
    super.key,
    required this.schedule,
    required this.onTaken,
    required this.onSnooze,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          child: Column(
            children: [
              const Spacer(),
              const TintedIcon(
                icon: Icons.notifications_active_rounded,
                color: ValerionTheme.refLeafDeep,
                size: 112,
                iconSize: 64,
              ),
              const SizedBox(height: 24),
              const Text(
                'Waktunya minum obat',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 36,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  color: ValerionTheme.darkText,
                ),
              ),
              const SizedBox(height: 28),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
                decoration: BoxDecoration(
                  color: ValerionTheme.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: ValerionTheme.softShadow,
                ),
                child: Column(
                  children: [
                    Text(
                      schedule.medicationName,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: ValerionTheme.darkText,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${schedule.dose} • ${schedule.mealTimingLabel}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        color: ValerionTheme.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              _ReminderAction(
                icon: Icons.check_circle_rounded,
                label: 'SUDAH DIMINUM',
                background: ValerionTheme.refLeafDeep,
                foreground: Colors.white,
                onTap: onTaken,
              ),
              const SizedBox(height: 12),
              _ReminderAction(
                icon: Icons.schedule_rounded,
                label: 'LEWATI / NANTI',
                background: ValerionTheme.refTeal.withValues(alpha: 0.10),
                foreground: ValerionTheme.refTeal,
                onTap: onSnooze,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReminderAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  const _ReminderAction({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: double.infinity,
        height: 76,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: foreground, size: 32),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
