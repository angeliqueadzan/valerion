import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/heart_warrior_profile.dart';
import '../../provider/auth_provider.dart';
import '../../provider/fall_guard_provider.dart';
import '../../service/api_service.dart';
import '../../service/firebase_auth_service.dart';
import '../../widget/ios_widgets.dart';

/// Heart Warrior's own profile tab: view-only identity/health summary +
/// logout. Health fields are filled by the Guardian (AGENTS.md <medalert>) —
/// there is deliberately no edit UI here, only "Belum diisi Guardian" when a
/// field is empty.
///
/// Returns a bare [ListView] (no own Scaffold/AppBar), matching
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

  Future<void> _tellGuardianLoggedOut() async {
    try {
      await _api.post('/emergency/status-notice', {'kind': 'logout'}).timeout(
          const Duration(seconds: 5));
    } catch (e) {
      // Offline, expired session or a slow server: logging out still proceeds.
      debugPrint('[Logout] guardian notice not sent: $e');
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showValerionConfirm(
      context,
      icon: Icons.logout_rounded,
      iconColor: ValerionTheme.refCoralDeep,
      title: 'Yakin ingin keluar?',
      message: 'Pemantauan jatuh berhenti sampai Anda masuk kembali.',
      confirmLabel: 'KELUAR',
      destructive: true,
    );
    if (confirmed != true) return;

    // Tell the Guardian first, while the session token is still valid. Calm
    // info push, best effort: it must never keep the user from logging out.
    await _tellGuardianLoggedOut();
    if (!mounted) return;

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

    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? ListView(children: const [
              SizedBox(height: 200),
              Center(
                  child:
                      CircularProgressIndicator(color: ValerionTheme.refTeal)),
            ])
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                const Text('Profil Saya',
                    style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: ValerionTheme.darkText)),
                const SizedBox(height: 20),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(_error!,
                        style: const TextStyle(
                            fontSize: 17, color: ValerionTheme.coralRedDark)),
                  ),
                Center(
                  child: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(
                        color: ValerionTheme.refTeal.withValues(alpha: 0.12),
                        shape: BoxShape.circle),
                    child: Center(
                      child: Text(_initials(name),
                          style: const TextStyle(
                              fontSize: 36,
                              fontWeight: FontWeight.w800,
                              color: ValerionTheme.refTeal)),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Center(
                  child: Text(name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: ValerionTheme.darkText)),
                ),
                if (user?.phoneNumber.isNotEmpty == true)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(user!.phoneNumber,
                          style: const TextStyle(
                              fontSize: 19, color: ValerionTheme.mutedText)),
                    ),
                  ),
                const SizedBox(height: 28),
                GroupedSection(
                  children: [
                    _InfoRow(
                      icon: Icons.favorite_rounded,
                      tint: ValerionTheme.refCoralDeep,
                      label: 'Diagnosis Utama',
                      value: _profile?.primaryDiagnosis,
                    ),
                    _InfoRow(
                      icon: Icons.cake_rounded,
                      tint: ValerionTheme.refTeal,
                      label: 'Usia',
                      value: _profile?.age != null
                          ? '${_profile!.age} tahun'
                          : null,
                    ),
                    _InfoRow(
                      icon: Icons.home_rounded,
                      tint: ValerionTheme.refTeal,
                      label: 'Alamat Rumah',
                      value: _profile?.homeAddress,
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 10, 8, 0),
                  child: Text(
                    'Data kesehatan diisi oleh Guardian Anda.',
                    style:
                        TextStyle(fontSize: 16, color: ValerionTheme.mutedText),
                  ),
                ),
                const SizedBox(height: 28),
                const _FreeFallGateRow(),
                const SizedBox(height: 28),
                DialogActionButton(
                  label: 'KELUAR',
                  kind: DialogActionKind.danger,
                  onPressed: _confirmLogout,
                ),
                const SizedBox(height: 20),
                const Center(
                  child: Text('Valerion v1.0.0',
                      style: TextStyle(
                          fontSize: 14, color: ValerionTheme.mutedText)),
                ),
              ],
            ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String label;
  final String? value;
  const _InfoRow({
    required this.icon,
    required this.tint,
    required this.label,
    this.value,
  });

  @override
  Widget build(BuildContext context) {
    final empty = value == null || value!.isEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        children: [
          TintedIcon(icon: icon, color: tint),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 16, color: ValerionTheme.mutedText)),
                const SizedBox(height: 2),
                Text(
                  empty ? 'Belum diisi Guardian' : value!,
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: empty
                          ? ValerionTheme.mutedText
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

/// Problem 3 (2026-11-27): the optional free-fall gate. OFF by default, so
/// the original detection rule runs unless the HW turns this on. The
/// subtitle states the trade-off in plain words, because turning it on can
/// make a slow fall go unnoticed.
class _FreeFallGateRow extends StatefulWidget {
  const _FreeFallGateRow();

  @override
  State<_FreeFallGateRow> createState() => _FreeFallGateRowState();
}

class _FreeFallGateRowState extends State<_FreeFallGateRow> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<FallGuardProvider>().loadFreeFallGate();
    });
  }

  @override
  Widget build(BuildContext context) {
    final fall = context.watch<FallGuardProvider>();
    final on = fall.enableFreeFallGate;
    return GroupedSection(
      children: [
        GroupedRow(
          icon: Icons.sensors_rounded,
          tint: ValerionTheme.refTeal,
          title: 'Deteksi jatuh lebih ketat',
          subtitle: on
              ? 'AKTIF. Ponsel yang ditaruh kasar tidak lagi dianggap jatuh. '
                  'Jatuh pelan (merosot dari kursi) bisa tidak terdeteksi.'
              : 'MATI (aturan standar). Aktifkan bila peringatan jatuh sering '
                  'muncul saat ponsel hanya ditaruh.',
          trailing: Semantics(
            label: 'Deteksi jatuh lebih ketat',
            toggled: on,
            child: Transform.scale(
              scale: 1.3,
              child: Switch(
                value: on,
                activeColor: ValerionTheme.refTeal,
                onChanged: (v) =>
                    context.read<FallGuardProvider>().setFreeFallGate(v),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
