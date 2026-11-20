import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../provider/emergency_provider.dart';
import '../../provider/fall_guard_provider.dart';
import '../../provider/medication_provider.dart';
import '../../provider/silent_mode_provider.dart';
import '../../service/api_service.dart';
import '../../service/fall_alarm_service.dart';
import '../../service/fall_guard_permissions.dart';
import '../../service/fall_guard_service.dart';
import '../../service/fall_sos_service.dart';
import '../../service/fcm_service.dart';
import '../../widget/neumorphic_widgets.dart';
import '../../widget/sos_result_overlay.dart';
import 'hw_profile_screen.dart';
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

  /// 0 = Beranda (SOS/Vale/Obat), 1 = Profil. Mirrors
  /// screen/guardian/dashboard_screen.dart's IndexedStack + bottom nav shape.
  int _tabIndex = 0;

  /// True when a FallGuard-critical permission (background location/sensors)
  /// is missing — e.g. revoked later in Settings or killed by the OEM's
  /// battery manager. FallGuard keeps running degraded; the banner tells the
  /// HW exactly what to do instead of failing silently.
  bool _permBanner = false;

  /// Android 14+: false when "Full-screen notifications" is not granted, so a
  /// fall alert cannot wake the screen and CANCEL can never be reached.
  bool _canWakeScreen = true;

  // Captured in initState so dispose() can detach the callback without touching
  // context. The provider lives at the app root and outlives this screen.
  late final FallGuardProvider _fallGuard;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fallGuard = context.read<FallGuardProvider>();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final emergency = context.read<EmergencyProvider>();
      await emergency.startBatteryMonitoring();
      await emergency.loadPendingSos();

      await _refreshPermissionBanner();
      final token = context.read<AuthProvider>().token ?? '';
      if (token.isNotEmpty) {
        await _fallGuard.start(authToken: token);
      }
      // Re-registers on every open, not just first login — the token can
      // rotate; backend UPDATE is idempotent (docs/FCM_STATUS.md item 3).
      await FcmService(ApiService()).initialize();
      // Pulls the Guardian-managed schedule and (re)schedules the local
      // medication reminders — after FCM init, which is what prompts for
      // the notification permission the reminders also need.
      if (!mounted) return;
      await context.read<MedicationProvider>().fetchSchedules();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
      // Picks up medications the Guardian added while the app was away.
      context.read<MedicationProvider>().fetchSchedules();
    }
  }

  Future<void> _refreshPermissionBanner() async {
    final status = await checkFallGuardPermissions();
    if (!mounted) return;
    setState(() {
      _permBanner = !status.fallGuardReady;
      _canWakeScreen = status.canWakeScreen;
    });
  }

  /// The FallGuard countdown reached 0 unacknowledged, or the HW tapped
  /// "KIRIM SOS SEKARANG". Dispatch the Red Alert SOS exactly once, then reset
  /// the FallGuard state machine. CLAUDE.md <fallguard>: "After countdown: send
  /// Red Alert FCM to Guardian + write to fall_events."
  Future<bool> _sendSos(
      {String source = 'sos_manual', String? subtitle}) async {
    if (_sendingSos) return false;
    setState(() => _sendingSos = true);
    // K-2: consume the shared prefetch (started when the SOS dialog / Vale
    // sheet opened) instead of a standalone 10 s fresh-fix acquisition.
    // Budget is 1 s; anything slower falls back to the OS last-known fix,
    // and a GPS-less payload stays valid (audit B3). Same contract as the
    // fall path (sendFallSos), so NFR-02 measures one send behaviour across
    // all SOS sources.
    final pos = await sosPositionPrefetch.resolveForSend();
    final provider = context.read<EmergencyProvider>();
    // S-7 / FR-16: the voice-escalation path (TIDAK_DIKENAL twice, repeated
    // classification failure, or offline) must surface the full-screen SOS
    // interface with the escalation reason — the subtitle used to be dropped
    // on the floor and the HW only got a SnackBar. The manual path keeps its
    // own confirmation dialog + SnackBar flow.
    if (subtitle != null) {
      final sendFuture =
          provider.triggerSOS(pos.lat, pos.lng, accuracy: pos.acc, source: source);
      var delivered = false;
      if (mounted) {
        delivered = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              useSafeArea: false,
              builder: (_) =>
                  VoiceSosOverlay(subtitle: subtitle, sendFuture: sendFuture),
            ) ??
            false;
      } else {
        delivered = await sendFuture;
      }
      if (!mounted) return delivered;
      setState(() => _sendingSos = false);
      return delivered;
    }
    final delivered = await provider.triggerSOS(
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
    // K-2: the 15 s in-app countdown dialog is the acquisition window — the
    // same trick the FallGuard countdown uses. resolveForSend() in _sendSos
    // waits at most 1 s for this fix. Repeated start() calls while an
    // acquisition is already running are ignored.
    sosPositionPrefetch.start();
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

  /// GEJALA/Yellow Alert confirmation step (CLAUDE.md L6: confirmation
  /// before any alert is raised, never auto-raised). No countdown/
  /// auto-escalation here unlike SOS — this is deliberately calm, not
  /// urgent. Shared by both trigger paths (FR-07 requires both): voice
  /// (Vale Voice GEJALA classification, [symptoms] = raw transcript) and
  /// the manual button (fixed [symptoms] label, no transcript to quote).
  Future<void> _confirmAndSendYellowAlert(String symptoms,
      {String triggerSource = 'voice'}) async {
    // K-2: same prefetch contract as the SOS paths — start acquiring while
    // the confirmation dialog is up, never spend the send on GPS afterwards.
    sosPositionPrefetch.start();
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Beri Tahu Guardian?'),
        content: Text(triggerSource == 'voice'
            ? 'Vale mendengar: "$symptoms". '
                'Beri tahu Guardian Anda sekarang?'
            : 'Laporkan gejala pra-sinkop (lemas/pusing) ke Guardian Anda sekarang?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('TIDAK', style: TextStyle(fontSize: 16)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.deepTeal,
                foregroundColor: Colors.white),
            child: const Text('YA, BERI TAHU', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
    if (proceed != true) return;

    // K-2: consume the prefetch started when this dialog opened — same 1 s
    // budget + last-known fallback as the SOS send path.
    final pos = await sosPositionPrefetch.resolveForSend();
    final delivered = await context.read<EmergencyProvider>().triggerYellowAlert(
          pos.lat,
          pos.lng,
          triggerSource: triggerSource,
          symptoms: symptoms,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(delivered
            ? 'Guardian sudah diberi tahu.'
            : 'Gagal mengirim. Periksa koneksi lalu coba lagi.'),
      ),
    );
  }

  void _openVale() {
    // K-2: the voice path has no confirmation dialog between hearing DARURAT
    // and sending, so the Vale session itself is the acquisition window:
    // STT listening + classification is usually longer than a GPS fix.
    // start() is a no-op while the SOS-dialog prefetch is still running.
    sosPositionPrefetch.start();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ValeVoiceButton(
        onTriggerSOS: ({String? subtitle}) =>
            _sendSos(source: 'sos_auto_voice', subtitle: subtitle),
        onTriggerYellowAlert: _confirmAndSendYellowAlert,
      ),
    );
  }

  /// Warning banner when FallGuard runs degraded (background location or
  /// sensors revoked). Points to Settings; dismissing only hides it until
  /// the next resume-check finds permissions still missing.
  Widget _permissionBanner() {
    final wakeIssue = !_canWakeScreen;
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
          Expanded(
            child: Text(
              wakeIssue
                  ? 'Notifikasi layar penuh belum aktif — peringatan jatuh tidak bisa membangunkan layar.'
                  : 'Izin lokasi/sensor belum lengkap — deteksi jatuh berjalan terbatas.',
              style: const TextStyle(fontSize: 14, color: ValerionTheme.darkText),
            ),
          ),
          TextButton(
            onPressed: () async {
              if (wakeIssue) {
                await FallGuardService().openFullScreenIntentSettings();
              } else {
                await openAppSettings();
              }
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
    final emergency = context.watch<EmergencyProvider>();
    final pending = emergency.pendingSos.length;
    final flushing = emergency.flushingPendingSos;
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
            // Guarded by flushingPendingSos (provider-side re-entrancy
            // guard, F4 in the audit report) — disabled here too so a
            // double-tap doesn't even attempt a second overlapping flush.
            onPressed: flushing
                ? null
                : () async {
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
            child: Text(flushing ? 'MENGIRIM...' : 'KIRIM'),
          ),
          TextButton(
            onPressed: flushing
                ? null
                : () => context.read<EmergencyProvider>().clearPendingSos(),
            child: const Text('HAPUS'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final silent = context.watch<SilentModeProvider>();

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  _buildHomeTab(context, silent),
                  HeartWarriorProfileScreen(onLoggedOut: widget.onLoggedOut),
                ],
              ),
            ),
            _buildBottomNav(),
          ],
        ),
      ),
    );
  }

  /// Beranda tab: greeting header + SOS/Vale/Obat content, matching the
  /// reference mockup (white bg, teal action cards, battery pill, Profil Saya
  /// card, Vale footer). The SOS control keeps its Ø220 size, gradients and
  /// confirm/long-press flow — only its inner label gains the heart icon and
  /// "DARURAT" line from the mockup.
  Widget _buildHomeTab(BuildContext context, SilentModeProvider silent) {
    final battery = context.watch<EmergencyProvider>().batteryLevel;
    return Column(
      children: [
        _buildGreetingHeader(context, silent, battery),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Column(
              children: [
                if (_permBanner || !_canWakeScreen) _permissionBanner(),
                if (context.watch<EmergencyProvider>().hasPendingSos)
                  _pendingSosBanner(),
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
                                ValerionTheme.refCoralLight,
                                ValerionTheme.refCoralDeep,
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
                                : const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.favorite,
                                          color: Colors.white, size: 56),
                                      SizedBox(height: 4),
                                      Text(
                                        'SOS',
                                        style: TextStyle(
                                          fontSize: 40,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                          letterSpacing: 2,
                                        ),
                                      ),
                                      Text(
                                        'DARURAT',
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                          letterSpacing: 2,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Text(
                  'TEKAN 3 DETIK',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.5,
                    color: ValerionTheme.mutedText,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _BigActionButton(
                        icon: Icons.medication,
                        label: 'Cek Obat',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const MedicationScreen()),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _BigActionButton(
                        icon: Icons.mic,
                        label: 'Suara Vale',
                        onTap: _openVale,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Separate row, not squeezed into the one above — FR-07
                // requires a manual Yellow Alert button in addition to the
                // voice path; adding a 3rd column there would shrink all
                // three buttons below the NFR-04 touch-target comfort zone.
                SizedBox(
                  width: double.infinity,
                  child: _BigActionButton(
                    icon: Icons.sick_outlined,
                    label: 'Lapor Gejala',
                    onTap: () => _confirmAndSendYellowAlert(
                      'Melaporkan gejala pra-sinkop (lemas/pusing) via tombol',
                      triggerSource: 'button',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _ProfileCard(
                  onTap: () => setState(() => _tabIndex = 1),
                ),
                const SizedBox(height: 12),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.volume_up,
                        color: ValerionTheme.sageGreen, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Vale siap membantu Anda',
                      style: TextStyle(
                          fontSize: 15, color: ValerionTheme.mutedText),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// White greeting header from the mockup: "Selamat Datang" + "Halo" on the
  /// left, battery pill + silent-mode toggle on the right. No HW display name
  /// is available client-side (User model carries no fullName), so the
  /// greeting stays name-less — documented deviation from "Halo, Pak Budi".
  Widget _buildGreetingHeader(
      BuildContext context, SilentModeProvider silent, int battery) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
      color: ValerionTheme.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Selamat Datang',
                      style: TextStyle(
                          fontSize: 16, color: ValerionTheme.mutedText)),
                  Text('Halo',
                      style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: ValerionTheme.darkText)),
                ],
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: ValerionTheme.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: ValerionTheme.softShadow,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.battery_std,
                        color: ValerionTheme.sageGreen, size: 20),
                    const SizedBox(width: 6),
                    Text(battery > 0 ? '$battery%' : '-',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                  ],
                ),
              ),
            ],
          ),
          // FR-25: a label, not just a speaker icon — an elderly user must be
          // able to read whether the mode is on. Lives in the header so it
          // stays one tap away; it is never hidden in a Settings screen.
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: Icon(
                silent.isSilentMode ? Icons.volume_off : Icons.volume_up,
                size: 24,
              ),
              label: Text(
                silent.isSilentMode ? 'Mode Senyap: AKTIF' : 'Mode Senyap: mati',
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600),
              ),
              style: TextButton.styleFrom(
                foregroundColor: silent.isSilentMode
                    ? ValerionTheme.sageGreen
                    : ValerionTheme.mutedText,
                minimumSize: const Size(48, 48),
              ),
              onPressed: () =>
                  context.read<SilentModeProvider>().toggle(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        border: Border(top: BorderSide(color: ValerionTheme.border)),
      ),
      padding: const EdgeInsets.only(bottom: 24, top: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _HwNavItem(
            icon: Icons.home,
            label: 'Beranda',
            isActive: _tabIndex == 0,
            onTap: () => setState(() => _tabIndex = 0),
          ),
          _HwNavItem(
            icon: Icons.person,
            label: 'Profil',
            isActive: _tabIndex == 1,
            onTap: () => setState(() => _tabIndex = 1),
          ),
        ],
      ),
    );
  }
}

class _HwNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _HwNavItem(
      {required this.icon,
      required this.label,
      required this.isActive,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minWidth: 88, minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  color: isActive
                      ? ValerionTheme.deepTeal
                      : ValerionTheme.mutedText,
                  size: 26),
              const SizedBox(height: 4),
              Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isActive
                          ? ValerionTheme.deepTeal
                          : ValerionTheme.mutedText)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Filled teal action card from the mockup: white icon on a translucent
/// circle + white bold label. Tactile size kept (>=96px tall).
class _BigActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _BigActionButton(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        height: 112,
        decoration: BoxDecoration(
          color: ValerionTheme.refTeal,
          borderRadius: BorderRadius.circular(20),
          boxShadow: ValerionTheme.softShadow,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 30),
            ),
            const SizedBox(height: 6),
            Text(label,
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

/// White "Profil Saya" card from the mockup; switches to the Profil tab.
class _ProfileCard extends StatelessWidget {
  final VoidCallback onTap;
  const _ProfileCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        decoration: BoxDecoration(
          color: ValerionTheme.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: ValerionTheme.softShadow,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: ValerionTheme.refTeal.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.person,
                  color: ValerionTheme.refTeal, size: 26),
            ),
            const SizedBox(width: 12),
            const Text('Profil Saya',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: ValerionTheme.refTeal)),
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

