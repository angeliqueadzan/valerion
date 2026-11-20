import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../config/theme.dart';
import '../../service/fall_guard_permissions.dart';
import '../../service/fall_guard_service.dart';
import '../../widget/neumorphic_widgets.dart';

/// Post-role, pre-pairing intro. Explains the always-on tracking (HW cannot
/// turn it off — AGENTS.md <fallguard>) and requests the runtime permissions
/// FallGuard and Vale Voice need. Purely informational; [onDone] advances the
/// app-root state machine to the pairing step.
class OnboardingScreen extends StatefulWidget {
  final bool isHeartWarrior;
  final VoidCallback onDone;

  const OnboardingScreen(
      {super.key, required this.isHeartWarrior, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _requesting = false;

  Future<void> _requestPermissionsAndContinue() async {
    setState(() => _requesting = true);
    FallGuardPermissionStatus? hwStatus;
    if (widget.isHeartWarrior) {
      // Staged: foreground location first, then background, sensors,
      // notification, mic — a joint batch is ignored by Android 11+.
      hwStatus = await requestFallGuardPermissions();
    } else {
      await Permission.notification.request();
    }
    if (!mounted) return;
    setState(() => _requesting = false);
    // Permanently denied critical permission: the system dialog will never
    // appear again, so deep-link to Settings instead of silently continuing
    // with a half-working FallGuard. Pairing is NOT blocked either way.
    if (hwStatus != null && hwStatus.needsSettings && mounted) {
      final open = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('Izin dibutuhkan'),
          content: const Text(
            'Deteksi jatuh butuh izin Lokasi (Selalu) dan Aktivitas Fisik. '
            'Buka Pengaturan untuk mengaktifkannya — FallGuard tetap berjalan '
            'dengan kemampuan terbatas sampai izin diberikan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('NANTI'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: ValerionTheme.deepTeal),
              child: const Text('BUKA PENGATURAN'),
            ),
          ],
        ),
      );
      if (open == true) await openAppSettings();
    }
    // Android 14+: without "Full-screen notifications" the fall alert cannot
    // wake the screen, so the countdown overlay is invisible and CANCEL can
    // never be reached. Deep-link straight to that OS screen.
    if (hwStatus != null && hwStatus.needsFullScreenIntent && mounted) {
      final open = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: const Text('Notifikasi layar penuh'),
          content: const Text(
            'Aktifkan "Notifikasi layar penuh" untuk Valerion supaya peringatan '
            'jatuh bisa membangunkan layar dan tombol Batal bisa ditekan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('NANTI'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: ValerionTheme.deepTeal),
              child: const Text('BUKA PENGATURAN'),
            ),
          ],
        ),
      );
      if (open == true) {
        await FallGuardService().openFullScreenIntentSettings();
      }
    }
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.isHeartWarrior
        ? const [
            _Point(Icons.mic, 'Vale Voice',
                'Ucapkan perintah seperti "Tolong" atau "Obat saya".'),
            _Point(Icons.sensors, 'Deteksi Jatuh',
                'Ponsel memantau gerakan untuk mendeteksi jika Anda terjatuh.'),
            _Point(Icons.location_on, 'Lokasi',
                'Guardian dapat melihat lokasi Anda. Pelacakan tidak dapat dimatikan.'),
          ]
        : const [
            _Point(Icons.notifications_active, 'Notifikasi Darurat',
                'Anda menerima SOS dan Yellow Alert dari Heart Warrior.'),
            _Point(Icons.link, 'Pairing',
                'Masukkan kode dari Heart Warrior untuk mulai memantau.'),
            _Point(Icons.medical_services, 'Data Kesehatan',
                'Anda mengisi jadwal obat dan data kesehatan Heart Warrior.'),
          ];

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              const Text('Selamat datang di Valerion',
                  style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 24),
              Expanded(
                child: ListView.separated(
                  itemCount: points.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 16),
                  itemBuilder: (_, i) => points[i],
                ),
              ),
              PrimaryGradientButton(
                label: _requesting ? 'MEMPROSES...' : 'LANJUTKAN',
                height: 64,
                onPressed: _requesting ? null : _requestPermissionsAndContinue,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _Point(this.icon, this.title, this.body);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
              color: ValerionTheme.deepTeal.withValues(alpha: 0.1),
              shape: BoxShape.circle),
          child: Icon(icon, color: ValerionTheme.deepTeal),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 4),
              Text(body,
                  style: const TextStyle(
                      fontSize: 14, color: ValerionTheme.mutedText)),
            ],
          ),
        ),
      ],
    );
  }
}
