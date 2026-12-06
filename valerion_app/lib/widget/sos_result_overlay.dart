import 'package:flutter/material.dart';

import '../config/theme.dart';

/// S-7 / FR-16: the full-screen SOS interface shown when Vale Voice escalates
/// automatically — TIDAK_DIKENAL twice in a row, a repeated classification
/// failure (same fail-safe counter), or no internet connection. Renders the
/// escalation reason ([subtitle]) that used to be dropped by the send path,
/// the live send status, and one TUTUP action. Coral, like the fall countdown
/// overlay, so both emergency surfaces look the same (NFR-04: emergency
/// title >= 28 sp).
class VoiceSosOverlay extends StatelessWidget {
  final String subtitle;
  final Future<bool> sendFuture;

  const VoiceSosOverlay({
    super.key,
    required this.subtitle,
    required this.sendFuture,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.refCoralDeep,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 156,
                  height: 156,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.sos, color: Colors.white, size: 92),
                ),
              ),
              const SizedBox(height: 24),
              const Text('SOS DARURAT',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              const SizedBox(height: 8),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, color: Colors.white)),
              const SizedBox(height: 24),
              FutureBuilder<bool>(
                future: sendFuture,
                builder: (_, snap) {
                  final String status;
                  final bool canPop;
                  if (snap.connectionState != ConnectionState.done) {
                    status = 'Mengirim SOS ke Guardian...';
                    canPop = false;
                  } else if (snap.data == true) {
                    status = 'SOS TERKIRIM KE GUARDIAN.';
                    canPop = true;
                  } else {
                    status =
                        'SOS BELUM TERKIRIM. Periksa koneksi, lalu tekan tombol SOS lagi.';
                    canPop = true;
                  }
                  return Column(
                    children: [
                      Text(status,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                      const SizedBox(height: 40),
                      ElevatedButton(
                        // Closing mid-send would leave the outcome unknown to
                        // the user, so TUTUP appears only once the send has a
                        // definite result. (A still-running send continues in
                        // the background; the offline queue covers failure.)
                        onPressed: canPop
                            ? () => Navigator.of(context).pop(snap.data == true)
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: ValerionTheme.refCoralDeep,
                          minimumSize: const Size(double.infinity, 68),
                        ),
                        child: const Text('TUTUP',
                            style: TextStyle(
                                fontSize: 22, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
