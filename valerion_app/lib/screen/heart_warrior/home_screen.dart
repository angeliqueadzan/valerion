import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../provider/emergency_provider.dart';
import '../../provider/fall_guard_provider.dart';
import '../../provider/silent_mode_provider.dart';
import '../../service/fall_alarm_service.dart';
import '../../service/fall_guard_permissions.dart';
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

class _HeartWarriorHomeScreenState extends State<HeartWarriorHomeScreen>
    with WidgetsBindingObserver {
  bool _sendingSos = false;
  bool _fallSosSent = false;

  /// True when a FallGuard-critical permission (background location/sensors)
  /// is missing — e.g. revoked later in Settings or killed by the OEM's
  /// battery manager. FallGuard keeps running degraded; the banner tells the
  /// HW exactly what to do instead of failing silently.
  bool _permBanner = false;

  // Captured in initState so dispose() can detach the callback without touching
  // context. The provider lives at the app root and outlives this screen.
  late final FallGuardProvider _fallGuard;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fallGuard = context.read<FallGuardProvider>();
    _fallGuard.onCountdownExpired = _handleFallExpiry;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final emergency = context.read<EmergencyProvider>();
      await emergency.startBatteryMonitoring();
      await emergency.loadPendingSos();

      await _refreshPermissionBanner();
      final token = context.read<AuthProvider>().token ?? '';
      if (token.isNotEmpty) {
        await _fallGuard.start(authToken: token);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fallGuard.onCountdownExpired = null;
    super.dispose();
  }

  /// Re-checks FallGuard permissions when the app returns from Settings (or
  /// from the background after the OEM revoked something) so the banner
  /// clears itself without requiring an app restart.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionBanner();
      context.read<EmergencyProvider>().loadPendingSos();
    }
  }

  Future<void> _refreshPermissionBanner() async {
    final status = await checkFallGuardPermissions();
    if (!mounted) return;
    setState(() => _permBanner = !status.fallGuardReady);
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

  Future<bool> _sendSos(
      {String source = 'sos_manual', String? subtitle}) async {
    if (_sendingSos) return false;
    setState(() => _sendingSos = true);
    final pos = await _currentPosition();
    final delivered =
        await context.read<EmergencyProvider>().triggerSOS(
              pos.lat,
              pos.lng,
              accuracy: pos.acc,
              source: source,
            );
    if (!mounted) return delivered;
    setState(() => _sendingSos = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(delivered
            ? 'SOS terkirim ke Guardian Anda.'
            : 'SOS belum terkirim. Periksa koneksi lalu tekan SOS lagi.'),
        backgroundColor:
            delivered ? ValerionTheme.coralRed : Colors.orange.shade800,
      ),
    );
    return delivered;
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

  /// Warning banner when FallGuard runs degraded (background location or
  /// sensors revoked). Points to Settings; dismissing only hides it until
  /// the next resume-check finds permissions still missing.
  Widget _permissionBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded,
              color: Colors.orange.shade800, size: 32),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Izin lokasi/sensor belum lengkap — deteksi jatuh berjalan terbatas.',
              style: TextStyle(fontSize: 14, color: ValerionTheme.darkText),
            ),
          ),
          TextButton(
            onPressed: () async {
              await openAppSettings();
            },
            child: const Text('PENGATURAN'),
          ),
          TextButton(
            onPressed: () async {
              final granted = await requestIgnoreBatteryOptimizations();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(granted
                      ? 'Valerion dikecualikan dari optimasi baterai.'
                      : 'Belum dikecualikan — ulangi via Pengaturan bila service sering mati.'),
                ),
              );
            },
            child: const Text('BATERAI'),
          ),
        ],
      ),
    );
  }

  /// Banner for SOS payloads that never reached the server (offline at press
  /// time). Sending stays a deliberate HW tap — never automatic.
  Widget _pendingSosBanner() {
    final pending =
        context.watch<EmergencyProvider>().pendingSos.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ValerionTheme.coralRed),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, color: ValerionTheme.coralRed, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$pending SOS belum terkirim (offline). Kirim ulang sekarang?',
              style:
                  const TextStyle(fontSize: 14, color: ValerionTheme.darkText),
            ),
          ),
          TextButton(
            onPressed: () async {
              final drained = await context
                  .read<EmergencyProvider>()
                  .flushPendingSos();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(drained
                      ? 'SOS tertunda terkirim ke Guardian.'
                      : 'Masih gagal — periksa koneksi lalu coba lagi.'),
                  backgroundColor: drained
                      ? ValerionTheme.coralRed
                      : Colors.orange.shade800,
                ),
              );
            },
            child: const Text('KIRIM'),
          ),
          TextButton(
            onPressed: () =>
                context.read<EmergencyProvider>().clearPendingSos(),
            child: const Text('HAPUS'),
          ),
        ],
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
              if (_permBanner) _permissionBanner(),
              if (context.watch<EmergencyProvider>().hasPendingSos)
                _pendingSosBanner(),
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
    // Manual-SOS countdown also alarms through Silent Mode (same rule as
    // the fall overlay); stopped in dispose() on every exit path.
    FallAlarmService.start();
    _tick();
  }

  @override
  void dispose() {
    FallAlarmService.stop();
    super.dispose();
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

/// Full-screen FallGuard countdown. The loud alarm + vibration start with
/// the overlay and stop when it leaves (cancel / send-now / SOS dispatched),
/// firing regardless of Silent Mode via the ALARM audio stream.
class _FallCountdownOverlay extends StatefulWidget {
  final int countdown;
  final VoidCallback onCancel;
  final Future<void> Function() onSendNow;

  const _FallCountdownOverlay({
    required this.countdown,
    required this.onCancel,
    required this.onSendNow,
  });

  @override
  State<_FallCountdownOverlay> createState() => _FallCountdownOverlayState();
}

class _FallCountdownOverlayState extends State<_FallCountdownOverlay> {
  @override
  void initState() {
    super.initState();
    FallAlarmService.start();
  }

  @override
  void dispose() {
    FallAlarmService.stop();
    super.dispose();
  }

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
              Text('Mengirim SOS dalam ${widget.countdown} detik',
                  style: const TextStyle(fontSize: 22, color: Colors.white)),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: widget.onCancel,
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
                  onPressed: widget.onSendNow,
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
