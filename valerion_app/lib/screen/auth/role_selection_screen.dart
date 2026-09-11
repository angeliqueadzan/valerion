import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';

/// Shown once after first login, before any role-specific flow. Sets the
/// account role via POST /auth/role (AGENTS.md <architecture>: one codebase,
/// two roles).
class RoleSelectionScreen extends StatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _pick(String role) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<AuthProvider>().selectRole(role);
      // App root reacts and navigates.
    } on ApiException catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Gagal menyimpan peran: $e';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('Anda menggunakan Valerion sebagai',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 32),
              _RoleCard(
                icon: Icons.favorite,
                color: ValerionTheme.coralRed,
                title: 'Heart Warrior',
                subtitle: 'Saya pengguna utama yang dipantau',
                onTap: _busy ? null : () => _pick('heart_warrior'),
              ),
              const SizedBox(height: 16),
              _RoleCard(
                icon: Icons.shield,
                color: ValerionTheme.deepTeal,
                title: 'Guardian',
                subtitle: 'Saya memantau anggota keluarga',
                onTap: _busy ? null : () => _pick('guardian'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 20),
                Text(_error!,
                    style: const TextStyle(color: ValerionTheme.coralRedDark)),
              ],
              if (_busy) ...[
                const SizedBox(height: 20),
                const CircularProgressIndicator(color: ValerionTheme.deepTeal),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _RoleCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: ValerionTheme.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: ValerionTheme.neumorphicShadow,
        ),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 32),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: ValerionTheme.darkText)),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 14, color: ValerionTheme.mutedText)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: ValerionTheme.mutedText),
          ],
        ),
      ),
    );
  }
}
