import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../config/theme.dart';
import '../../service/fall_guard_permissions.dart';
import '../../service/fall_guard_service.dart';
import '../../widget/ios_widgets.dart';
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
      final open = await showValerionConfirm(
        context,
        icon: Icons.privacy_tip_rounded,
        iconColor: ValerionTheme.accentAmber,
        title: 'Izin dibutuhkan',
        message:
            'Deteksi jatuh butuh izin Lokasi (Selalu) dan Aktivitas Fisik. '
            'Buka Pengaturan untuk mengaktifkannya. FallGuard tetap berjalan '
            'dengan kemampuan terbatas sampai izin diberikan.',
        confirmLabel: 'BUKA PENGATURAN',
        cancelLabel: 'NANTI',
      );
      if (open == true) await openAppSettings();
    }
    // Android 14+: without "Full-screen notifications" the fall alert cannot
    // wake the screen, so the countdown overlay is invisible and CANCEL can
    // never be reached. Deep-link straight to that OS screen.
    if (hwStatus != null && hwStatus.needsFullScreenIntent && mounted) {
      final open = await showValerionConfirm(
        context,
        icon: Icons.screen_lock_portrait_rounded,
        iconColor: ValerionTheme.accentAmber,
        title: 'Notifikasi layar penuh',
        message:
            'Aktifkan "Notifikasi layar penuh" untuk Valerion supaya peringatan '
            'jatuh bisa membangunkan layar dan tombol Batal bisa ditekan.',
        confirmLabel: 'BUKA PENGATURAN',
        cancelLabel: 'NANTI',
      );
      if (open == true) {
        await FallGuardService().openFullScreenIntentSettings();
      }
    }
    // Unlocked phone in use (home screen / another app): Android shows the
    // fall alert screen there only with "Display over other apps".
    if (hwStatus != null && hwStatus.needsOverlay && mounted) {
      final open = await showValerionConfirm(
        context,
        icon: Icons.layers_rounded,
        iconColor: ValerionTheme.accentAmber,
        title: 'Tampil di atas aplikasi lain',
        message:
            'Aktifkan "Tampil di atas aplikasi lain" untuk Valerion supaya '
            'layar peringatan jatuh langsung muncul walau Anda sedang di layar '
            'utama atau memakai aplikasi lain.',
        confirmLabel: 'BUKA PENGATURAN',
        cancelLabel: 'NANTI',
      );
      if (open == true) {
        await FallGuardService().openOverlaySettings();
      }
    }
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.isHeartWarrior
        ? const [
            _Point(Icons.mic_rounded, ValerionTheme.refTeal, 'Vale Voice',
                'Ucapkan perintah seperti "Tolong" atau "Obat saya".'),
            _Point(Icons.sensors_rounded, ValerionTheme.refTeal,
                'Deteksi Jatuh',
                'Ponsel memantau gerakan untuk mendeteksi jika Anda terjatuh.'),
            _Point(Icons.location_on_rounded, ValerionTheme.refCoralDeep,
                'Lokasi',
                'Guardian dapat melihat lokasi Anda. Pelacakan tidak dapat dimatikan.'),
          ]
        : const [
            _Point(Icons.notifications_active_rounded,
                ValerionTheme.refCoralDeep, 'Notifikasi Darurat',
                'Anda menerima SOS dan Yellow Alert dari Heart Warrior.'),
            _Point(Icons.link_rounded, ValerionTheme.refTeal, 'Pairing',
                'Masukkan kode dari Heart Warrior untuk mulai memantau.'),
            _Point(Icons.medical_services_rounded,
                ValerionTheme.refTeal, 'Data Kesehatan',
                'Anda mengisi jadwal obat dan data kesehatan Heart Warrior.'),
          ];

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Selamat datang di Valerion',
                  style: TextStyle(
                      fontSize: 36,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 28),
              Expanded(
                child: ListView.separated(
                  itemCount: points.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 22),
                  itemBuilder: (_, i) => points[i],
                ),
              ),
              PrimaryGradientButton(
                label: _requesting ? 'MEMPROSES...' : 'LANJUTKAN',
                height: 68,
                radius: 20,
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
  final Color color;
  final String title;
  final String body;
  const _Point(this.icon, this.color, this.title, this.body);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TintedIcon(icon: icon, color: color, size: 60, iconSize: 32),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 4),
              Text(body,
                  style: const TextStyle(
                      fontSize: 18,
                      height: 1.35,
                      color: ValerionTheme.mutedText)),
            ],
          ),
        ),
      ],
    );
  }
}
