import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../provider/emergency_provider.dart';
import '../../provider/fall_guard_provider.dart';
import '../../provider/silent_mode_provider.dart';
import '../../widget/neumorphic_widgets.dart';
import 'medication_screen.dart';
import 'voice_button.dart';

/// Heart Warrior home screen: the panic-proof SOS surface, Vale Voice entry,
/// medication shortcut, and the FallGuard countdown overlay.
///
/// Accessibility (AGENTS.md <accessibility>): SOS target >= 120x120 dp, large
/// type, max two steps to emergency. The SOS countdown alarm must sound even in
/// Silent Mode — Silent Mode only mutes Vale Voice audio and medication tones.
class HeartWarriorHomeScreen extends StatefulWidget {
  final VoidCallback? onLoggedOut;
  const HeartWarriorHomeScreen({super.key, this.onLoggedOut});

  @override
  State<HeartWarriorHomeScreen> createState() => _HeartWarriorHomeScreenState();
}

class _HeartWarriorHomeScreenState extends State<HeartWarriorHomeScreen> {
  bool _sendingSos = false;
  bool _fallSosSent = false;

  // Captured in initState so dispose() can detach the callback without touching
  // context. The provider lives at the app root and outlives this screen.
  late final FallGuardProvider _fallGuard;

  @override
  void initState() {
    super.initState();
    _fallGuard = context.read<FallGuardProvider>();
    _fallGuard.onCountdownExpired = _handleFallExpiry;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final emergency = context.read<EmergencyProvider>();
      await emergency.startBatteryMonitoring();

      final token = context.read<AuthProvider>().token ?? '';
      if (token.isNotEmpty) {
        await _fallGuard.start(authToken: token);
      }
    });
  }

  @override
  void dispose() {
    _fallGuard.onCountdownExpired = null;
    super.dispose();
  }

  /// The FallGuard countdown reached 0 unacknowledged, or the HW tapped
  /// "KIRIM SOS SEKARANG". Dispatch the Red Alert SOS exactly once, then reset
  /// the FallGuard state machine. CLAUDE.md <fallguard>: "After countdown: send
  /// Red Alert FCM to Guardian + write to fall_events."
  Future<void> _handleFallExpiry() async {
    if (_fallSosSent) return;
    _fallSosSent = true;
    try {
      await _sendSos(source: 'fall_detected');
      if (mounted) _fallGuard.acknowledgeSosSent();
    } finally {
      _fallSosSent = false;
    }
  }

  Future<({double lat, double lng, double? acc})> _currentPosition() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
      final p = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      return (lat: p.latitude, lng: p.longitude, acc: p.accuracy);
    } catch (_) {
      return (lat: 0.0, lng: 0.0, acc: null);
    }
  }

  Future<void> _sendSos(
      {String source = 'sos_manual', String? subtitle}) async {
    if (_sendingSos) return;
    setState(() => _sendingSos = true);
    final pos = await _currentPosition();
    await context.read<EmergencyProvider>().triggerSOS(
          pos.lat,
          pos.lng,
          accuracy: pos.acc,
        );
    if (!mounted) return;
    setState(() => _sendingSos = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('SOS terkirim ke Guardian Anda.'),
        backgroundColor: ValerionTheme.coralRed,
      ),
    );
  }

  Future<void> _confirmAndSendSos() async {
    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CountdownDialog(
        seconds: 15,
        title: 'MENGIRIM SOS',
        onExpireLabel: 'KIRIM SEKARANG',
      ),
    );
    if (proceed == true) {
      await _sendSos();
    }
  }

  void _openVale() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ValeVoiceButton(
        onTriggerSOS: ({String? subtitle}) =>
            _sendSos(source: 'sos_auto_voice', subtitle: subtitle),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final silent = context.watch<SilentModeProvider>();
    final fall = context.watch<FallGuardProvider>();

    // FallGuard countdown overlay takes over the screen while a fall is suspected.
    if (fall.fallSuspected) {
      return _FallCountdownOverlay(
        countdown: fall.countdown,
        onCancel: () => context.read<FallGuardProvider>().cancelCountdown(),
        // Same path as an unacknowledged countdown expiry; _handleFallExpiry's
        // guard + the provider's _sosDispatched flag prevent a double send.
        onSendNow: _handleFallExpiry,
      );
    }

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(
        title: const Text('Valerion'),
        actions: [
          IconButton(
            iconSize: 28,
            tooltip: silent.isSilentMode
                ? 'Mode Senyap aktif'
                : 'Mode Senyap nonaktif',
            icon:
                Icon(silent.isSilentMode ? Icons.volume_off : Icons.volume_up),
            onPressed: () => context.read<SilentModeProvider>().toggle(),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 8),
              const Text(
                'Tekan tombol besar jika Anda butuh bantuan darurat',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, color: ValerionTheme.darkText),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: Center(
                  child: Semantics(
                    button: true,
                    label: 'Tombol SOS darurat',
                    child: TactileTap(
                      onTap: _sendingSos ? null : _confirmAndSendSos,
                      onLongPress: _sendingSos ? null : _sendSos,
                      customBorder: const CircleBorder(),
                      child: Ink(
                        width: 220,
                        height: 220,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              ValerionTheme.coralRedLight,
                              ValerionTheme.coralRedDark
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                                color: Color(0x55E5484D),
                                blurRadius: 32,
                                spreadRadius: 8),
                          ],
                        ),
                        child: Center(
                          child: _sendingSos
                              ? const CircularProgressIndicator(
                                  color: Colors.white)
                              : const Text(
                                  'SOS',
                                  style: TextStyle(
                                    fontSize: 56,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                    letterSpacing: 4,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _BigActionButton(
                      icon: Icons.mic,
                      label: 'Vale Voice',
                      color: ValerionTheme.deepTeal,
                      onTap: _openVale,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _BigActionButton(
                      icon: Icons.medication,
                      label: 'Obat Saya',
                      color: ValerionTheme.sageGreen,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const MedicationScreen()),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _BigActionButton(
      {required this.icon,
      required this.label,
      required this.color,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        height: 96,
        decoration: BoxDecoration(
          color: ValerionTheme.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: ValerionTheme.neumorphicShadow,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 32),
            const SizedBox(height: 6),
            Text(label,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: ValerionTheme.darkText)),
          ],
        ),
      ),
    );
  }
}

/// Generic 15s confirmation countdown (manual SOS). Pops `true` if it expires
/// or the user taps "send now", `false` on cancel.
class _CountdownDialog extends StatefulWidget {
  final int seconds;
  final String title;
  final String onExpireLabel;
  const _CountdownDialog(
      {required this.seconds,
      required this.title,
      required this.onExpireLabel});

  @override
  State<_CountdownDialog> createState() => _CountdownDialogState();
}

class _CountdownDialogState extends State<_CountdownDialog> {
  late int _remaining = widget.seconds;

  @override
  void initState() {
    super.initState();
    _tick();
  }

  Future<void> _tick() async {
    while (_remaining > 0 && mounted) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      setState(() => _remaining--);
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(widget.title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
      content: Text(
        'SOS akan dikirim dalam $_remaining detik.',
        style: const TextStyle(fontSize: 18),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('BATAL', style: TextStyle(fontSize: 18)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          style:
              ElevatedButton.styleFrom(backgroundColor: ValerionTheme.coralRed),
          child:
              Text(widget.onExpireLabel, style: const TextStyle(fontSize: 18)),
        ),
      ],
    );
  }
}

/// Full-screen FallGuard countdown. Loud/haptic cue belongs here and must fire
/// regardless of Silent Mode (not wired to an audio asset in this
/// reconstruction — see report).
class _FallCountdownOverlay extends StatelessWidget {
  final int countdown;
  final VoidCallback onCancel;
  final Future<void> Function() onSendNow;

  const _FallCountdownOverlay({
    required this.countdown,
    required this.onCancel,
    required this.onSendNow,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.coralRed,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.warning_amber_rounded,
                  color: Colors.white, size: 96),
              const SizedBox(height: 16),
              const Text('TERDETEKSI JATUH',
                  style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              const SizedBox(height: 8),
              Text('Mengirim SOS dalam $countdown detik',
                  style: const TextStyle(fontSize: 22, color: Colors.white)),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: onCancel,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: ValerionTheme.coralRed,
                    padding: const EdgeInsets.symmetric(vertical: 20),
                  ),
                  child: const Text('SAYA BAIK-BAIK SAJA',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: onSendNow,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                  ),
                  child: const Text('KIRIM SOS SEKARANG',
                      style: TextStyle(fontSize: 20)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
