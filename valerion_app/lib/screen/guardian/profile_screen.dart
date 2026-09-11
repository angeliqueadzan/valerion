import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../service/firebase_auth_service.dart';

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

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final guardianName = user != null && user.phoneNumber.isNotEmpty
        ? user.phoneNumber
        : 'Guardian';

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
                                  Text('Terhubung',
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: ValerionTheme.sageGreen)),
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
                        icon: Icons.notifications_active_outlined,
                        label: 'Pengaturan Notifikasi',
                        color: ValerionTheme.sageGreen,
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Segera hadir')),
                        ),
                      ),
                      const Divider(height: 1),
                      _MenuTile(
                        icon: Icons.help_outline,
                        label: 'Bantuan',
                        color: ValerionTheme.deepTeal,
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Segera hadir')),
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
  final VoidCallback onTap;

  const _MenuTile(
      {required this.icon,
      required this.label,
      required this.color,
      this.danger = false,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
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
    );
  }
}
