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
import 'provider/guardian_provider.dart';
import 'provider/medication_provider.dart';
import 'provider/silent_mode_provider.dart';
import 'screen/auth/login_screen.dart';
import 'screen/auth/onboarding_screen.dart';
import 'screen/auth/role_selection_screen.dart';
import 'screen/guardian/dashboard_screen.dart';
import 'screen/guardian/guardian_pairing_screen.dart';
import 'screen/guardian/hw_health_form_screen.dart';
import 'screen/heart_warrior/home_screen.dart';
import 'screen/heart_warrior/pairing_code_screen.dart';
import 'service/fcm_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  // Must be registered before runApp — firebase_messaging requirement.
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  await initializeDateFormatting('id_ID', null);

  final auth = AuthProvider();
  final silent = SilentModeProvider();
  final fallGuard = FallGuardProvider();
  await auth.bootstrap();
  await silent.load();
  auth.bindFallGuardStop(fallGuard.stop);

  runApp(ValerionApp(auth: auth, silent: silent, fallGuard: fallGuard));
}

class ValerionApp extends StatelessWidget {
  final AuthProvider auth;
  final SilentModeProvider silent;
  final FallGuardProvider fallGuard;
  const ValerionApp(
      {super.key,
      required this.auth,
      required this.silent,
      required this.fallGuard});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: silent),
        ChangeNotifierProvider(create: (_) => EmergencyProvider()),
        ChangeNotifierProvider(create: (_) => MedicationProvider()),
        ChangeNotifierProvider(create: (_) => GuardianProvider()),
        ChangeNotifierProvider.value(value: fallGuard),
      ],
      child: MaterialApp(
        title: 'Valerion',
        debugShowCheckedModeBanner: false,
        theme: ValerionTheme.theme,
        home: const _AppRoot(),
      ),
    );
  }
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
    return _RoleFlow(key: ValueKey('flow-${auth.user?.id}-${auth.user?.role}'), isHeartWarrior: isHW);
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
