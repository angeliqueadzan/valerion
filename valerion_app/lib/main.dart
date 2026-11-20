import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config/theme.dart';
import 'provider/auth_provider.dart';
import 'provider/emergency_provider.dart';
import 'provider/fall_guard_provider.dart';
import 'provider/guardian_notification_provider.dart';
import 'provider/guardian_provider.dart';
import 'provider/medication_provider.dart';
import 'provider/silent_mode_provider.dart';
import 'provider/voice_session_provider.dart';
import 'screen/auth/login_screen.dart';
import 'screen/auth/onboarding_screen.dart';
import 'screen/auth/role_selection_screen.dart';
import 'screen/guardian/dashboard_screen.dart';
import 'screen/guardian/guardian_pairing_screen.dart';
import 'screen/guardian/hw_health_form_screen.dart';
import 'screen/heart_warrior/fall_countdown_overlay.dart';
import 'screen/heart_warrior/home_screen.dart';
import 'screen/heart_warrior/pairing_code_screen.dart';
import 'service/api_service.dart';
import 'service/fcm_service.dart';
import 'service/firebase_auth_service.dart';
import 'service/fall_sos_service.dart';
import 'service/medication_reminder_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  // Must be registered before runApp — firebase_messaging requirement.
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  await initializeDateFormatting('id_ID', null);

  final auth = AuthProvider();
  final silent = SilentModeProvider();
  final fallGuard = FallGuardProvider();
  final emergency = EmergencyProvider();
  final voiceSession = VoiceSessionProvider();
  final guardianInbox = GuardianNotificationProvider();
  await auth.bootstrap();
  await silent.load();
  // Silent Mode mutes medication reminder tones; keep already-scheduled
  // reminders in step whenever the HW toggles it.
  await MedicationReminderService.setSilent(silent.isSilentMode);
  silent.addListener(
      () => MedicationReminderService.setSilent(silent.isSilentMode));
  auth.bindFallGuardStop(fallGuard.stop);
  // S-12: logout also clears this patient's queued unsent SOS so the next
  // account on the device never inherits another patient's emergency data.
  auth.bindEmergencyCleanup(emergency.clearPendingSos);
  // K-07: a 401 first tries a silent refresh (Firebase ID token -> new JWT)
  // and re-sends the request. Only when that refresh is definitively
  // rejected does the user drop back to LoginScreen via _AppRoot's
  // auth.isLoggedIn gate — see ApiService.onRefreshToken / onUnauthorized.
  ApiService.onRefreshToken =
      () => auth.refreshSession(FirebaseAuthService().idTokenForRefresh);
  // K-07 B3: explain the drop to the login form. Without a reason the patient
  // only sees the OTP screen reappear and stops trusting the app.
  ApiService.onUnauthorized = () => auth.logout(
        reason: 'Sesi Anda berakhir karena tidak dapat diperbarui. '
            'Masuk kembali agar FallGuard tetap aktif memantau Anda.',
      );

  // Every provider sits ABOVE MaterialApp: the global FallGuard overlay lives
  // in MaterialApp.builder and must be able to read FallGuardProvider before
  // any route (including LoginScreen) is mounted.
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: silent),
        ChangeNotifierProvider.value(value: emergency),
        ChangeNotifierProvider(create: (_) => MedicationProvider()),
        ChangeNotifierProvider(create: (_) => GuardianProvider()),
        ChangeNotifierProvider.value(value: fallGuard),
        ChangeNotifierProvider.value(value: voiceSession),
        ChangeNotifierProvider.value(value: guardianInbox),
      ],
      child: const ValerionApp(),
    ),
  );
}

class ValerionApp extends StatelessWidget {
  const ValerionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Valerion',
      debugShowCheckedModeBanner: false,
      theme: ValerionTheme.theme,
      builder: (context, child) {
        final fall = context.watch<FallGuardProvider>();
        return Stack(
          children: [
            child ?? const SizedBox.shrink(),
            if (fall.fallSuspected)
              Positioned.fill(
                child: FallCountdownOverlay(
                  countdown: fall.countdown,
                  sosDispatched: fall.sosDispatched,
                  onCancel: () =>
                      context.read<FallGuardProvider>().cancelCountdown(),
                  onSendNow: () => context.read<FallGuardProvider>().sendNow(),
                ),
              ),
          ],
        );
      },
      home: const _FallGuardSosBinder(child: _AppRoot()),
    );
  }
}

/// Injects the SOS dispatch into FallGuardProvider once, at app root. The
/// provider outlives every route, so a countdown that expires while the app is
/// backgrounded (or on a non-home route) still sends the Red Alert.
class _FallGuardSosBinder extends StatefulWidget {
  final Widget child;
  const _FallGuardSosBinder({required this.child});

  @override
  State<_FallGuardSosBinder> createState() => _FallGuardSosBinderState();
}

class _FallGuardSosBinderState extends State<_FallGuardSosBinder> {
  late final FallGuardProvider _fallGuard;
  late final EmergencyProvider _emergency;

  @override
  void initState() {
    super.initState();
    _fallGuard = context.read<FallGuardProvider>();
    _emergency = context.read<EmergencyProvider>();
    _fallGuard.sendSos = () => sendFallSos(_emergency);
    _fallGuard.startSosPrefetch = sosPositionPrefetch.start;
  }

  @override
  void dispose() {
    _fallGuard.sendSos = null;
    _fallGuard.startSosPrefetch = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AppRoot extends StatelessWidget {
  const _AppRoot();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (!auth.bootstrapped) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: ValerionTheme.deepTeal)),
      );
    }
    if (!auth.isLoggedIn) return const LoginScreen();
    if (!auth.hasRole) return const RoleSelectionScreen();

    final isHW = auth.user?.isHeartWarrior ?? false;
    return ValueListenableBuilder<bool>(
      valueListenable: ApiService.sessionDegraded,
      builder: (context, degraded, _) => Column(
        children: [
          // Only while signed in: a degraded session means the token the
          // native SOS uses may be dead, so the warning must outlive any
          // screen change and cannot be dismissed (K-07 B1).
          if (degraded) const _SessionDegradedBanner(),
          Expanded(
            // The banner consumes the status-bar inset itself; letting the
            // Scaffold below re-apply it leaves a dead strip beneath the strip.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: degraded,
              child: _RoleFlow(
                key: ValueKey('flow-${auth.user?.id}-${auth.user?.role}'),
                isHeartWarrior: isHW,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Non-dismissable strip shown when the silent refresh has failed repeatedly.
///
/// A SnackBar or dialog would disappear or block the elderly UI; a persistent
/// strip states the risk once, at the top, without stealing a tap. It is
/// cleared by the next successful refresh or by a fresh login, not by the user.
class _SessionDegradedBanner extends StatelessWidget {
  const _SessionDegradedBanner();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ValerionTheme.coralRedDark,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.wifi_off, color: Colors.white, size: 24),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Koneksi tidak stabil. Sesi belum diperbarui — '
                  'sambungkan internet agar FallGuard dan SOS tetap aman.',
                  style:
                      TextStyle(color: Colors.white, fontSize: 15, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Local navigation state machine for a signed-in, role-selected user:
/// onboarding -> pairing -> (guardian: health form) -> dashboard/home.
/// The HW pairing screen self-checks /pairing/status and skips itself when
/// already paired; the Guardian pairing screen checks
/// GET /guardian/heart-warriors instead (a Guardian may have more than one
/// linked HW, so a single paired/unpaired flag no longer applies).
class _RoleFlow extends StatefulWidget {
  final bool isHeartWarrior;
  const _RoleFlow({super.key, required this.isHeartWarrior});

  @override
  State<_RoleFlow> createState() => _RoleFlowState();
}

enum _Step { loading, onboarding, pairing, healthForm, main }

class _RoleFlowState extends State<_RoleFlow> {
  _Step _step = _Step.loading;

  // Set when GuardianPairingScreen links a new HW, so HwHealthFormScreen
  // knows which of the (up to 3) linked HWs to fill in the health form for.
  String? _pendingHealthFormHwId;

  String get _onboardKey => 'valerion.onboarded.${widget.isHeartWarrior ? 'hw' : 'guardian'}';

  @override
  void initState() {
    super.initState();
    _resolveStart();
  }

  Future<void> _resolveStart() async {
    final prefs = await SharedPreferences.getInstance();
    final onboarded = prefs.getBool(_onboardKey) ?? false;
    if (!mounted) return;
    setState(() => _step = onboarded ? _Step.pairing : _Step.onboarding);
  }

  Future<void> _finishOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardKey, true);
    if (!mounted) return;
    setState(() => _step = _Step.pairing);
  }

  void _logout() {
    context.read<AuthProvider>().logout();
  }

  @override
  Widget build(BuildContext context) {
    switch (_step) {
      case _Step.loading:
        return const Scaffold(
          body: Center(child: CircularProgressIndicator(color: ValerionTheme.deepTeal)),
        );

      case _Step.onboarding:
        return OnboardingScreen(
          isHeartWarrior: widget.isHeartWarrior,
          onDone: _finishOnboarding,
        );

      case _Step.pairing:
        if (widget.isHeartWarrior) {
          return PairingCodeScreen(onContinue: () => setState(() => _step = _Step.main));
        }
        return GuardianPairingScreen(
          onAlreadyPaired: () => setState(() => _step = _Step.main),
          onLinked: (heartWarriorId) => setState(() {
            _pendingHealthFormHwId = heartWarriorId;
            _step = _Step.healthForm;
          }),
        );

      case _Step.healthForm:
        return HwHealthFormScreen(
          heartWarriorId: _pendingHealthFormHwId!,
          onSubmitted: () => setState(() => _step = _Step.main),
        );

      case _Step.main:
        if (widget.isHeartWarrior) {
          return HeartWarriorHomeScreen(onLoggedOut: _logout);
        }
        return GuardianDashboardScreen(onLoggedOut: _logout);
    }
  }
}
