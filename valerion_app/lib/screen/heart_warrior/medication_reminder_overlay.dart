import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../widget/neumorphic_widgets.dart';

/// Full-screen medication reminder matching the reference mockup: green
/// backdrop, bell icon, "WAKTU MINUM OBAT!" + name/dose display text, capsule
/// illustration, and two large action buttons.
///
/// Local-only trigger (no FCM — see docs/FCM_STATUS.md): the caller decides
/// when to push this route. [onTaken] confirms the dose via the existing
/// adherence endpoint; [onSnooze] only pops (dismiss lokal, nothing is
/// recorded — the backend has no skip endpoint).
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
      backgroundColor: ValerionTheme.refLeafDark,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.notifications,
                    color: Colors.white, size: 52),
              ),
              const SizedBox(height: 16),
              const Text(
                'WAKTU MINUM\nOBAT!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 40,
                  height: 1.15,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${schedule.medicationName} - ${schedule.dose}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const Expanded(child: Center(child: _CapsuleIllustration())),
              _ReminderButton(
                icon: Icons.check,
                label: 'SUDAH DIMINUM',
                color: ValerionTheme.refLeafDeep,
                onTap: onTaken,
              ),
              const SizedBox(height: 12),
              _ReminderButton(
                icon: Icons.close,
                label: 'LEWATI / NANTI',
                // Mockup sampled #F16969, but white on it is only ~2.9:1.
                // refCoralDeep clears 4.5:1 (~5.0:1) — user judges the look.
                color: ValerionTheme.refCoralDeep,
                onTap: onSnooze,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two-tone capsule drawn from boxes (no asset file): coral left half,
/// navy right half, white divider — as in the mockup.
class _CapsuleIllustration extends StatelessWidget {
  const _CapsuleIllustration();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: ValerionTheme.softShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 72,
            decoration: const BoxDecoration(
              color: ValerionTheme.refCoral,
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(36),
              ),
            ),
          ),
          Container(width: 4, height: 72, color: Colors.white),
          Container(
            width: 44,
            height: 72,
            decoration: const BoxDecoration(
              color: ValerionTheme.refNavy,
              borderRadius: BorderRadius.horizontal(
                right: Radius.circular(36),
              ),
            ),
            child: const Center(
              child: Text(
                '500',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReminderButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ReminderButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
          boxShadow: ValerionTheme.softShadow,
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.25),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 30),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
