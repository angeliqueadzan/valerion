import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// Full-screen FallGuard countdown. Rendered from `MaterialApp.builder` so it
/// is visible on every route, including while the app is backgrounded and the
/// fall-alert full-screen intent brings the activity forward.
///
/// The loud alarm + vibration are owned by FallGuardProvider, not this widget:
/// the widget is not built while the app is backgrounded, but the alarm must
/// still sound then.
class FallCountdownOverlay extends StatelessWidget {
  final int countdown;
  final bool sosDispatched;
  final VoidCallback onCancel;
  final VoidCallback onSendNow;

  const FallCountdownOverlay({
    super.key,
    required this.countdown,
    required this.sosDispatched,
    required this.onCancel,
    required this.onSendNow,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // refCoralDeep: white text on it is ~5.0:1 (coralRed was ~4.0:1).
      backgroundColor: ValerionTheme.refCoralDeep,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 156,
                height: 156,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.warning_amber_rounded,
                    color: Colors.white, size: 92),
              ),
              const SizedBox(height: 24),
              const Text('TERDETEKSI JATUH',
                  style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              const SizedBox(height: 8),
              Text(
                  sosDispatched
                      ? 'Mengirim SOS ke Guardian...'
                      : 'Mengirim SOS dalam $countdown detik',
                  // NFR-04: emergency-screen text >= 28 sp.
                  style: const TextStyle(fontSize: 28, color: Colors.white)),
              const SizedBox(height: 40),
              // Once sosDispatched flips true, the SOS can no longer be
              // stopped (FallGuardProvider.cancelCountdown no-ops by then —
              // see F2, reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
              // Disabled here instead of hidden so the HW sees *why* nothing
              // happens if they still tap it, rather than a dead control.
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: sosDispatched ? null : onCancel,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    disabledBackgroundColor:
                        Colors.white.withValues(alpha: 0.4),
                    foregroundColor: ValerionTheme.refCoralDeep,
                    disabledForegroundColor:
                        ValerionTheme.refCoralDeep.withValues(alpha: 0.6),
                    padding: const EdgeInsets.symmetric(vertical: 22),
                  ),
                  child: Text(
                      sosDispatched
                          ? 'SOS SEDANG TERKIRIM'
                          : 'SAYA BAIK-BAIK SAJA',
                      // NFR-04: emergency action label >= 28 sp.
                      style: const TextStyle(
                          fontSize: 28, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: sosDispatched ? null : onSendNow,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor:
                        Colors.white.withValues(alpha: 0.5),
                    side: const BorderSide(color: Colors.white),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                  ),
                  child: const Text('KIRIM SOS SEKARANG',
                      // NFR-04: emergency action label >= 28 sp.
                      style: TextStyle(fontSize: 28)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
