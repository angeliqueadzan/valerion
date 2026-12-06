import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../service/api_service.dart';
import '../../widget/ios_widgets.dart';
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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            const Text('Pilih peran Anda',
                style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: ValerionTheme.darkText)),
            const SizedBox(height: 8),
            const Text('Anda menggunakan Valerion sebagai',
                style:
                    TextStyle(fontSize: 20, color: ValerionTheme.mutedText)),
            const SizedBox(height: 32),
            _RoleCard(
              icon: Icons.favorite_rounded,
              color: ValerionTheme.refCoralDeep,
              title: 'Heart Warrior',
              subtitle: 'Saya pengguna utama yang dipantau',
              onTap: _busy ? null : () => _pick('heart_warrior'),
            ),
            const SizedBox(height: 16),
            _RoleCard(
              icon: Icons.shield_rounded,
              color: ValerionTheme.refTeal,
              title: 'Guardian',
              subtitle: 'Saya memantau anggota keluarga',
              onTap: _busy ? null : () => _pick('guardian'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 20),
              Text(_error!,
                  style: const TextStyle(
                      fontSize: 17, color: ValerionTheme.coralRedDark)),
            ],
            if (_busy) ...[
              const SizedBox(height: 24),
              const Center(
                  child: CircularProgressIndicator(color: ValerionTheme.refTeal)),
            ],
          ],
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
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$title. $subtitle',
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
        ),
        child: TactileTap(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Ink(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: ValerionTheme.white,
              borderRadius: BorderRadius.circular(24),
              border: ValerionTheme.cardBorder,
            ),
            child: Row(
              children: [
                TintedIcon(icon: icon, color: color, size: 72, iconSize: 38),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: ValerionTheme.darkText)),
                      const SizedBox(height: 4),
                      Text(subtitle,
                          style: const TextStyle(
                              fontSize: 17,
                              height: 1.3,
                              color: ValerionTheme.mutedText)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 34, color: ValerionTheme.placeholder),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
