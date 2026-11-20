import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import '../../config/theme.dart';
import '../../model/heart_warrior_profile.dart';
import '../../provider/auth_provider.dart';
import '../../provider/guardian_provider.dart';
import '../../service/api_service.dart';
import '../../service/firebase_auth_service.dart';
import 'guardian_medication_screen.dart';
import 'guardian_pairing_screen.dart';
import 'help_screen.dart';
import 'hw_health_form_screen.dart';
import 'saved_locations_screen.dart';

/// Guardian's own profile tab. Reference: code/UI/components/valerion/profile-screen.tsx
class ProfileScreen extends StatelessWidget {
  final String? hwName;
  final bool hwLinked;
  final VoidCallback? onLoggedOut;

  const ProfileScreen(
      {super.key, this.hwName, this.hwLinked = false, this.onLoggedOut});

  String _initials(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Yakin ingin keluar?',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('BATAL')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.coralRed),
            child: const Text('KELUAR'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await FirebaseAuthService().signOut();
    if (!context.mounted) return;
    await context.read<AuthProvider>().logout();
    onLoggedOut?.call();
  }

  /// Pushes GuardianPairingScreen (in "add another" mode) to link a 2nd/3rd
  /// HW, then HwHealthFormScreen for its health data, then pops back here —
  /// the onboarding step machine in _RoleFlow is never touched.
  Future<void> _addHeartWarrior(BuildContext context) async {
    final guardianProvider = context.read<GuardianProvider>();
    if (guardianProvider.heartWarriors.length >= maxHeartWarriorsPerGuardian) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Guardian sudah mencapai batas maksimal 3 Heart Warrior'),
          backgroundColor: ValerionTheme.coralRed,
        ),
      );
      return;
    }

    final linkedId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GuardianPairingScreen(
          isAddingAnother: true,
          onAlreadyPaired: () {},
          onLinked: (heartWarriorId) =>
              Navigator.of(context).pop(heartWarriorId),
        ),
      ),
    );
    if (linkedId == null || !context.mounted) return;

    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HwHealthFormScreen(
          heartWarriorId: linkedId,
          onSubmitted: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (!context.mounted) return;
    if (submitted == true) {
      await context.read<GuardianProvider>().fetchHeartWarriors();
    }
  }

  /// Edits the currently-selected linked HW's health data. GET-then-push:
  /// reads the current profile first so HwHealthFormScreen can pre-fill,
  /// instead of showing a blank form for data that already exists.
  Future<void> _editHeartWarrior(BuildContext context) async {
    final selected = context.read<GuardianProvider>().selected;
    if (selected == null) return;

    HeartWarriorProfile existing;
    try {
      final json = await ApiService().get(
          '/heart-warrior/profile?heart_warrior_id=${selected.heartWarriorId}');
      existing = HeartWarriorProfile.fromJson(json);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gagal memuat data kesehatan. Coba lagi.'),
          backgroundColor: ValerionTheme.coralRed,
        ),
      );
      return;
    }
    if (!context.mounted) return;

    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HwHealthFormScreen(
          heartWarriorId: selected.heartWarriorId,
          existing: existing,
          onSubmitted: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (!context.mounted) return;
    if (submitted == true) {
      await context.read<GuardianProvider>().fetchHeartWarriors();
    }
  }

  /// Opens medication management for the currently-selected linked HW.
  void _manageMedications(BuildContext context) {
    final selected = context.read<GuardianProvider>().selected;
    if (selected == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GuardianMedicationScreen(
          heartWarriorId: selected.heartWarriorId,
          heartWarriorName: selected.fullName,
        ),
      ),
    );
  }

  /// Opens saved locations (L10) for the currently-selected linked HW.
  void _manageSavedLocations(BuildContext context) {
    final selected = context.read<GuardianProvider>().selected;
    if (selected == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SavedLocationsScreen(heartWarriorId: selected.heartWarriorId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final guardianName = user != null && user.phoneNumber.isNotEmpty
        ? user.phoneNumber
        : 'Guardian';
    final atHeartWarriorCap =
        context.watch<GuardianProvider>().heartWarriors.length >=
            maxHeartWarriorsPerGuardian;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          color: ValerionTheme.deepTeal,
          child: const Text('Profil Guardian',
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white)),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                      color: ValerionTheme.deepTeal.withValues(alpha: 0.1),
                      shape: BoxShape.circle),
                  child: Center(
                    child: Text(_initials(guardianName),
                        style: const TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.bold,
                            color: ValerionTheme.deepTeal)),
                  ),
                ),
                const SizedBox(height: 12),
                Text(guardianName,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: ValerionTheme.darkText)),
                const SizedBox(height: 24),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: ValerionTheme.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: ValerionTheme.neumorphicShadow,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                            color:
                                ValerionTheme.coralRed.withValues(alpha: 0.1),
                            shape: BoxShape.circle),
                        child: const Icon(Icons.favorite,
                            color: ValerionTheme.coralRed, size: 28),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('HEART WARRIOR TERHUBUNG',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: ValerionTheme.mutedText,
                                    letterSpacing: 0.5)),
                            const SizedBox(height: 4),
                            Text(
                              hwLinked ? (hwName ?? '-') : 'Belum terhubung',
                              style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: ValerionTheme.darkText),
                            ),
                            if (hwLinked) ...[
                              const SizedBox(height: 4),
                              const Row(
                                children: [
                                  Icon(Icons.check_circle,
                                      size: 16, color: ValerionTheme.sageGreen),
                                  SizedBox(width: 4),
                                  // NFR-04: sageGreen is 3.39:1 on white and
                                  // fails AA for 14 sp text (the icon above
                                  // stays sageGreen — non-text only needs 3:1).
                                  Text('Terhubung',
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: ValerionTheme.deepTeal)),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: ValerionTheme.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: ValerionTheme.neumorphicShadow,
                  ),
                  child: Column(
                    children: [
                      _MenuTile(
                        icon: Icons.person_add_alt_1,
                        label: atHeartWarriorCap
                            ? 'Batas Maksimal 3 Heart Warrior Tercapai'
                            : 'Tambah Heart Warrior',
                        color: ValerionTheme.deepTeal,
                        enabled: !atHeartWarriorCap,
                        onTap: () => _addHeartWarrior(context),
                      ),
                      if (hwLinked) ...[
                        const Divider(height: 1),
                        _MenuTile(
                          icon: Icons.edit_note,
                          label: 'Edit Data Kesehatan',
                          color: ValerionTheme.deepTeal,
                          onTap: () => _editHeartWarrior(context),
                        ),
                        const Divider(height: 1),
                        _MenuTile(
                          icon: Icons.medication_outlined,
                          label: 'Kelola Obat',
                          color: ValerionTheme.deepTeal,
                          onTap: () => _manageMedications(context),
                        ),
                        const Divider(height: 1),
                        _MenuTile(
                          icon: Icons.place_outlined,
                          label: 'Lokasi Tersimpan',
                          color: ValerionTheme.deepTeal,
                          onTap: () => _manageSavedLocations(context),
                        ),
                      ],
                      const Divider(height: 1),
                      _MenuTile(
                        icon: Icons.notifications_active_outlined,
                        label: 'Pengaturan Notifikasi',
                        color: ValerionTheme.sageGreen,
                        onTap: () async {
                          // Opens the OS app-settings page: this is the repair
                          // path for a Guardian whose alerts are blocked by a
                          // revoked permission, not the first-time prompt
                          // (that lives in onboarding + FcmService.initialize).
                          final opened = await openAppSettings();
                          if (!opened && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Buka Pengaturan > Aplikasi > Valerion > '
                                    'Notifikasi secara manual.'),
                              ),
                            );
                          }
                        },
                      ),
                      const Divider(height: 1),
                      _MenuTile(
                        icon: Icons.help_outline,
                        label: 'Bantuan',
                        color: ValerionTheme.deepTeal,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const HelpScreen()),
                        ),
                      ),
                      const Divider(height: 1),
                      _MenuTile(
                        icon: Icons.logout,
                        label: 'Keluar',
                        color: ValerionTheme.coralRed,
                        danger: true,
                        onTap: () => _confirmLogout(context),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Text('Valerion v1.0.0',
                    style: TextStyle(
                        fontSize: 12, color: ValerionTheme.mutedText)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool danger;
  final bool enabled;
  final VoidCallback onTap;

  const _MenuTile(
      {required this.icon,
      required this.label,
      required this.color,
      this.danger = false,
      this.enabled = true,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.5,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: danger
                            ? ValerionTheme.coralRed
                            : ValerionTheme.darkText)),
              ),
              const Icon(Icons.chevron_right, color: ValerionTheme.mutedText),
            ],
          ),
        ),
      ),
    );
  }
}
