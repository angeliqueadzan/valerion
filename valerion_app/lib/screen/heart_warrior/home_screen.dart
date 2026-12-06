import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/heart_warrior_profile.dart';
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
import '../../widget/ios_widgets.dart';
import '../../widget/neumorphic_widgets.dart';
import 'dose_reminder.dart';
import 'hw_profile_screen.dart';
import 'medication_screen.dart';
import 'silent_mode_screen.dart';
import 'symptom_picker_screen.dart';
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
  final _watcher = GlobalKey<DoseReminderWatcherState>();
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

  /// False when "Display over other apps" is not granted: on the home screen
  /// or in another app a fall then shows only a notification, not the
  /// countdown screen with its cancel button.
  bool _canShowOverApps = true;

  /// First word of the name the Guardian entered for this patient; null until
  /// the profile loads or when none was entered (the greeting then says "Halo").
  String? _firstName;

  // Captured in initState so dispose() can detach the callback without touching
  // context. The provider lives at the app root and outlives this screen.
  late final FallGuardProvider _fallGuard;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fallGuard = context.read<FallGuardProvider>();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _loadFirstName();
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
      await _watcher.currentState?.check();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Cosmetic only (greeting): a failed fetch leaves the neutral "Halo", it
  /// never blocks the SOS surface, so the error is intentionally not surfaced.
  Future<void> _loadFirstName() async {
    try {
      final resp = await ApiService().get('/heart-warrior/profile');
      final full = HeartWarriorProfile.fromJson(resp).fullName.trim();
      if (!mounted || full.isEmpty) return;
      setState(() => _firstName = full.split(RegExp(r'\s+')).first);
    } on ApiException {
      // Keep the neutral greeting.
    }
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
      _canShowOverApps = status.canShowOverApps;
    });
  }

  /// The FallGuard countdown reached 0 unacknowledged, or the HW tapped
  /// "KIRIM SOS SEKARANG". Dispatch the Red Alert SOS exactly once, then reset
  /// the FallGuard state machine. CLAUDE.md <fallguard>: "After countdown: send
  /// Red Alert FCM to Guardian + write to fall_events."
  Future<bool> _sendSos({String source = 'sos_manual'}) async {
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
    final proceed = await showValerionPage<bool>(
      context,
      (ctx) => const _CountdownDialog(
        seconds: 15,
        title: 'MENGIRIM SOS',
        onExpireLabel: 'KIRIM SEKARANG',
      ),
    );
    if (proceed == true) {
      await _sendSos();
    }
  }

  /// SOS sent from the Vale page without any UI of its own: Vale shows the
  /// "mengirim / terkirim" pop-up itself and stays open, so this only does the
  /// work (shared GPS prefetch, then the Red Alert) and reports delivery.
  Future<bool> _sosInBackground({required String source}) async {
    final provider = context.read<EmergencyProvider>();
    sosPositionPrefetch.start();
    final pos = await sosPositionPrefetch.resolveForSend();
    return provider.triggerSOS(pos.lat, pos.lng,
        accuracy: pos.acc, source: source);
  }

  /// Yellow Alert POST without UI; returns whether it was delivered. The
  /// confirmation (CLAUDE.md L6) happens before this is called: inline on the
  /// Vale page for voice, on the symptom picker for the button.
  Future<bool> _postYellowAlert(String symptoms, String triggerSource) async {
    final provider = context.read<EmergencyProvider>();
    sosPositionPrefetch.start();
    final pos = await sosPositionPrefetch.resolveForSend();
    return provider.triggerYellowAlert(
      pos.lat,
      pos.lng,
      triggerSource: triggerSource,
      symptoms: symptoms,
    );
  }

  /// Manual Yellow Alert (the L6 fallback button): the HW picks what they feel
  /// on a full-screen list, and pressing "BERI TAHU GUARDIAN" there IS the
  /// confirmation (no second dialog), so the Guardian receives concrete
  /// symptoms instead of a fixed sentence.
  Future<void> _reportSymptomsByButton() async {
    sosPositionPrefetch.start();
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const SymptomPickerScreen(),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    await _sendYellowAlert(picked, 'button');
  }

  Future<void> _sendYellowAlert(String symptoms, String triggerSource) async {
    // K-2: consume the prefetch started before the picker — same 1 s budget +
    // last-known fallback as the SOS send path.
    final delivered = await _postYellowAlert(symptoms, triggerSource);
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
    // A full-screen page (not a bottom sheet over a dimmed home): one task on
    // the screen, with a clear way back to the home screen.
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: ValerionTheme.softWhite,
          body: SafeArea(
            // Both callbacks send in the background and return delivery; the
            // Vale page stays open and shows the progress itself.
            child: ValeVoiceButton(
              onTriggerSOS: ({String? subtitle}) =>
                  _sosInBackground(source: 'sos_auto_voice'),
              onTriggerYellowAlert: (symptoms) =>
                  _postYellowAlert(symptoms, 'voice'),
            ),
          ),
        ),
      ),
    );
  }

  /// Shared shell for the two status banners (degraded FallGuard permissions,
  /// unsent SOS): tinted card, short text, then the actions underneath so the
  /// buttons never fight the text for width on a narrow phone.
  Widget _noticeCard({
    required IconData icon,
    required Color color,
    required String text,
    required List<Widget> actions,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(text,
                    style: const TextStyle(
                        fontSize: 17,
                        height: 1.35,
                        color: ValerionTheme.darkText)),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(spacing: 4, children: actions),
          ),
        ],
      ),
    );
  }

  /// Warning banner when FallGuard runs degraded (background location or
  /// sensors revoked). Points to Settings; dismissing only hides it until
  /// the next resume-check finds permissions still missing.
  Widget _permissionBanner() {
    final wakeIssue = !_canWakeScreen;
    // Checked after the wake issue: both lead to a different OS screen, one
    // at a time; the banner re-checks on resume and moves to the next one.
    final overlayIssue = !wakeIssue && !_canShowOverApps;
    return _noticeCard(
      icon: Icons.warning_amber_rounded,
      color: ValerionTheme.accentAmber,
      text: wakeIssue
          ? 'Notifikasi layar penuh belum aktif. Peringatan jatuh tidak bisa membangunkan layar.'
          : overlayIssue
              ? 'Izin "Tampil di atas aplikasi lain" belum aktif. Saat Anda di layar utama atau aplikasi lain, peringatan jatuh hanya muncul sebagai notifikasi.'
              : 'Izin lokasi/sensor belum lengkap. Deteksi jatuh berjalan terbatas.',
      actions: [
        TextButton(
          onPressed: () async {
            if (wakeIssue) {
              await FallGuardService().openFullScreenIntentSettings();
            } else if (overlayIssue) {
              await FallGuardService().openOverlaySettings();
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
                    : 'Belum dikecualikan. Ulangi via Pengaturan bila service sering mati.'),
              ),
            );
          },
          child: const Text('BATERAI'),
        ),
      ],
    );
  }

  /// Banner for SOS payloads that never reached the server (offline at press
  /// time). Sending stays a deliberate HW tap, never automatic.
  Widget _pendingSosBanner() {
    final emergency = context.watch<EmergencyProvider>();
    final pending = emergency.pendingSos.length;
    final flushing = emergency.flushingPendingSos;
    return _noticeCard(
      icon: Icons.cloud_off_rounded,
      color: ValerionTheme.refCoralDeep,
      text: '$pending SOS belum terkirim (offline). Kirim ulang sekarang?',
      actions: [
        TextButton(
          // Guarded by flushingPendingSos (provider-side re-entrancy
          // guard, F4 in the audit report) — disabled here too so a
          // double-tap doesn't even attempt a second overlapping flush.
          onPressed: flushing
              ? null
              : () async {
                  final drained =
                      await context.read<EmergencyProvider>().flushPendingSos();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(drained
                          ? 'SOS tertunda terkirim ke Guardian.'
                          : 'Masih gagal. Periksa koneksi lalu coba lagi.'),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final silent = context.watch<SilentModeProvider>();

    return DoseReminderWatcher(
      key: _watcher,
      child: Scaffold(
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
      ),
    );
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h >= 4 && h < 11) return 'Selamat pagi';
    if (h >= 11 && h < 15) return 'Selamat siang';
    if (h >= 15 && h < 18) return 'Selamat sore';
    return 'Selamat malam';
  }

  /// Beranda tab: greeting, the panic-proof SOS control, two large shortcut
  /// tiles, and one grouped list for the secondary actions. A scroll view, so
  /// a small phone or a large system font never overflows. The SOS control
  /// keeps its >=120 dp target and its confirm / long-press flow.
  Widget _buildHomeTab(BuildContext context, SilentModeProvider silent) {
    final battery = context.watch<EmergencyProvider>().batteryLevel;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        _buildGreetingHeader(battery),
        const SizedBox(height: 20),
        if (_permBanner || !_canWakeScreen || !_canShowOverApps)
          _permissionBanner(),
        if (context.watch<EmergencyProvider>().hasPendingSos)
          _pendingSosBanner(),
        Center(child: _buildSosButton()),
        const SizedBox(height: 4),
        const Center(
          child: Text(
            'Tekan untuk meminta bantuan',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w500,
              color: ValerionTheme.mutedText,
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: _HomeTile(
                icon: Icons.medication_rounded,
                label: 'Cek Obat',
                color: ValerionTheme.refTeal,
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const MedicationScreen()),
                  );
                  await _watcher.currentState?.check();
                },
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _HomeTile(
                icon: Icons.mic_rounded,
                label: 'Suara Vale',
                color: ValerionTheme.refTeal,
                onTap: _openVale,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // FR-07 requires a manual Yellow Alert path next to the voice one
        // (CLAUDE.md L6: the button is the fallback). It stays reachable but
        // sits below the primary actions. FR-25: Mode Senyap is a labelled
        // switch, so the HW can read whether it is on, one tap from home.
        GroupedSection(
          children: [
            GroupedRow(
              icon: Icons.sick_outlined,
              tint: ValerionTheme.accentAmber,
              title: 'Lapor Gejala',
              subtitle:
                  'Pilih apa yang Anda rasakan, lalu beri tahu Guardian Anda',
              onTap: _reportSymptomsByButton,
            ),
            GroupedRow(
              icon: silent.isSilentMode
                  ? Icons.notifications_off_rounded
                  : Icons.notifications_active_rounded,
              tint: ValerionTheme.mutedText,
              title: 'Mode Senyap',
              subtitle: silent.isSilentMode
                  ? 'AKTIF. Suara Vale dan pengingat obat dimatikan.'
                  : 'MATI. Ketuk untuk melihat penjelasannya.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SilentModeScreen()),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Greeting + battery. The name comes from the HW profile the Guardian
  /// filled in; until it loads (or if it is empty) the title stays "Halo".
  Widget _buildGreetingHeader(int battery) {
    final low = battery > 0 && battery <= 15;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _greeting(),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: ValerionTheme.mutedText,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _firstName ?? 'Halo',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: ValerionTheme.darkText,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          label: battery > 0
              ? 'Baterai $battery persen'
              : 'Baterai tidak diketahui',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: ValerionTheme.white,
              borderRadius: BorderRadius.circular(24),
              border: ValerionTheme.cardBorder,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  low
                      ? Icons.battery_alert_rounded
                      : Icons.battery_full_rounded,
                  color: low
                      ? ValerionTheme.refCoralDeep
                      : ValerionTheme.sageGreen,
                  size: 26,
                ),
                const SizedBox(width: 6),
                Text(
                  battery > 0 ? '$battery%' : '-',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ValerionTheme.darkText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The SOS control. The soft halo is drawn by two plain circles OUTSIDE the
  /// tappable Material, so nothing is clipped to a square (the old glow was a
  /// BoxShadow painted inside the ripple surface and got cut at its bounds).
  Widget _buildSosButton() {
    const core = 224.0;
    Widget halo(double size, double alpha) => IgnorePointer(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: ValerionTheme.refCoralDeep.withValues(alpha: alpha),
            ),
          ),
        );
    return Semantics(
      button: true,
      label: 'Tombol SOS darurat',
      child: SizedBox(
        width: core + 64,
        height: core + 64,
        child: Stack(
          alignment: Alignment.center,
          children: [
            halo(core + 64, 0.08),
            halo(core + 32, 0.14),
            TactileTap(
              onTap: _sendingSos ? null : _confirmAndSendSos,
              onLongPress: _sendingSos ? null : _sendSos,
              customBorder: const CircleBorder(),
              child: Ink(
                width: core,
                height: core,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      ValerionTheme.refCoralDark,
                      ValerionTheme.refCoralDeep,
                    ],
                  ),
                ),
                child: Center(
                  child: _sendingSos
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.favorite_rounded,
                                color: Colors.white, size: 52),
                            SizedBox(height: 2),
                            Text(
                              'SOS',
                              style: TextStyle(
                                fontSize: 48,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 2,
                              ),
                            ),
                            Text(
                              'DARURAT',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                letterSpacing: 3,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNav() {
    return Container(
      decoration: const BoxDecoration(
        color: ValerionTheme.white,
        border:
            Border(top: BorderSide(color: ValerionTheme.hairline, width: 0.5)),
      ),
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: _HwNavItem(
              icon: Icons.home_outlined,
              activeIcon: Icons.home_rounded,
              label: 'Beranda',
              isActive: _tabIndex == 0,
              onTap: () => setState(() => _tabIndex = 0),
            ),
          ),
          Expanded(
            child: _HwNavItem(
              icon: Icons.person_outline_rounded,
              activeIcon: Icons.person_rounded,
              label: 'Profil',
              isActive: _tabIndex == 1,
              onTap: () => setState(() => _tabIndex = 1),
            ),
          ),
        ],
      ),
    );
  }
}

class _HwNavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _HwNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive ? ValerionTheme.refTeal : ValerionTheme.mutedText;
    return Semantics(
      button: true,
      selected: isActive,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(isActive ? activeIcon : icon, color: color, size: 30),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Large white shortcut tile: tinted icon above a bold label (>=128 dp tall).
class _HomeTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _HomeTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: TactileTap(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          height: 136,
          decoration: BoxDecoration(
            color: ValerionTheme.white,
            borderRadius: BorderRadius.circular(24),
            border: ValerionTheme.cardBorder,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TintedIcon(icon: icon, color: color, size: 60, iconSize: 32),
              const SizedBox(height: 10),
              Text(label,
                  style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: ValerionTheme.darkText)),
            ],
          ),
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
    return ValerionPage(
      icon: Icons.warning_amber_rounded,
      iconColor: ValerionTheme.refCoralDeep,
      title: widget.title,
      message: 'SOS akan dikirim ke Guardian Anda.',
      body: Semantics(
        label: 'SOS dikirim dalam $_remaining detik',
        excludeSemantics: true,
        child: Column(
          children: [
            Text('$_remaining',
                style: const TextStyle(
                    fontSize: 84,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    color: ValerionTheme.refCoralDeep)),
            const Text('detik',
                style: TextStyle(fontSize: 20, color: ValerionTheme.mutedText)),
          ],
        ),
      ),
      actions: [
        DialogActionButton(
          label: widget.onExpireLabel,
          kind: DialogActionKind.danger,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        DialogActionButton(
          label: 'BATAL, KEMBALI KE BERANDA',
          kind: DialogActionKind.secondary,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}
