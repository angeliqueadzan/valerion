import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/heart_warrior_profile.dart';
import '../../provider/auth_provider.dart';
import '../../service/api_service.dart';
import '../../service/firebase_auth_service.dart';

/// Heart Warrior's own profile tab: view-only identity/health summary +
/// logout. Health fields are filled by the Guardian (AGENTS.md <medalert>) —
/// there is deliberately no edit UI here, only "Belum diisi Guardian" when a
/// field is empty.
///
/// Returns a bare [Column] (no own Scaffold/AppBar), matching
/// screen/guardian/profile_screen.dart: it is one tab of the HW home
/// screen's IndexedStack, sharing that Scaffold's bottom nav.
class HeartWarriorProfileScreen extends StatefulWidget {
  final VoidCallback? onLoggedOut;
  const HeartWarriorProfileScreen({super.key, this.onLoggedOut});

  @override
  State<HeartWarriorProfileScreen> createState() =>
      _HeartWarriorProfileScreenState();
}

class _HeartWarriorProfileScreenState extends State<HeartWarriorProfileScreen> {
  final _api = ApiService();
  HeartWarriorProfile? _profile;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await _api.get('/heart-warrior/profile');
      if (!mounted) return;
      setState(() {
        _profile = HeartWarriorProfile.fromJson(resp);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  String _initials(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Yakin ingin keluar?',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('BATAL', style: TextStyle(fontSize: 16))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.coralRed),
            child: const Text('KELUAR', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await FirebaseAuthService().signOut();
    if (!mounted) return;
    await context.read<AuthProvider>().logout();
    widget.onLoggedOut?.call();
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final name = _profile?.fullName.isNotEmpty == true
        ? _profile!.fullName
        : 'Heart Warrior';

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          color: ValerionTheme.deepTeal,
          child: const Text('Profil Saya',
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white)),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                        color: ValerionTheme.deepTeal))
                : ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(_error!,
                              style: const TextStyle(
                                  fontSize: 16,
                                  color: ValerionTheme.coralRedDark)),
                        ),
                      Center(
                        child: Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                              color:
                                  ValerionTheme.deepTeal.withValues(alpha: 0.1),
                              shape: BoxShape.circle),
                          child: Center(
                            child: Text(_initials(name),
                                style: const TextStyle(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: ValerionTheme.deepTeal)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: Text(name,
                            style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: ValerionTheme.darkText)),
                      ),
                      if (user?.phoneNumber.isNotEmpty == true)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(user!.phoneNumber,
                                style: const TextStyle(
                                    fontSize: 16,
                                    color: ValerionTheme.mutedText)),
                          ),
                        ),
                      const SizedBox(height: 24),
                      _InfoCard(
                        icon: Icons.favorite,
                        label: 'Diagnosis Utama',
                        value: _profile?.primaryDiagnosis,
                      ),
                      const SizedBox(height: 12),
                      _InfoCard(
                        icon: Icons.cake,
                        label: 'Usia',
                        value: _profile?.age != null
                            ? '${_profile!.age} tahun'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      _InfoCard(
                        icon: Icons.home,
                        label: 'Alamat Rumah',
                        value: _profile?.homeAddress,
                      ),
                      const SizedBox(height: 8),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          'Data kesehatan diisi oleh Guardian Anda.',
                          style: TextStyle(
                              fontSize: 13, color: ValerionTheme.mutedText),
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _confirmLogout,
                          icon: const Icon(Icons.logout),
                          label: const Text('KELUAR',
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: ValerionTheme.coralRed,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 18),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Center(
                        child: Text('Valerion v1.0.0',
                            style: TextStyle(
                                fontSize: 12, color: ValerionTheme.mutedText)),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? value;
  const _InfoCard({required this.icon, required this.label, this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
                color: ValerionTheme.deepTeal.withValues(alpha: 0.1),
                shape: BoxShape.circle),
            child: Icon(icon, color: ValerionTheme.deepTeal, size: 24),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 13, color: ValerionTheme.mutedText)),
                const SizedBox(height: 2),
                Text(
                  (value == null || value!.isEmpty)
                      ? 'Belum diisi Guardian'
                      : value!,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: (value == null || value!.isEmpty)
                          ? ValerionTheme.placeholder
                          : ValerionTheme.darkText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
