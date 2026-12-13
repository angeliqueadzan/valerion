import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/saved_location_style.dart';
import '../../config/theme.dart';
import '../../model/emergency.dart';
import '../../model/saved_location.dart';
import '../../model/today_medication.dart';
import '../../provider/emergency_provider.dart';
import '../../provider/guardian_notification_provider.dart';
import '../../provider/guardian_provider.dart';
import '../../provider/medication_provider.dart';
import '../../service/address_resolver.dart';
import '../../service/api_service.dart';
import '../../service/fcm_service.dart';
import '../../widget/guardian_nav_bar.dart';
import '../../widget/neumorphic_widgets.dart';
import 'activity_screen.dart';
import 'alert_location_sheet.dart';
import 'guardian_medication_screen.dart';
import 'notification_screen.dart';
import 'profile_screen.dart';

/// Filters Beranda's "Aktivitas Hari Ini" preview list (Plan G3–G4):
/// - Always retains every `active` alert regardless of date so an unresolved
///   emergency from yesterday is never hidden.
/// - Includes non-active alerts whose local timestamp falls on `now`'s local
///   calendar day.
/// - Caps the preview at [maxItems] (default 5), unless there are more than
///   [maxItems] active alerts (safety takes precedence over truncation).
List<EmergencyAlert> filterBerandaTodayAlerts(
  List<EmergencyAlert> alerts, {
  DateTime? now,
  int maxItems = 5,
}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final active = <EmergencyAlert>[];
  final todayRest = <EmergencyAlert>[];
  for (final a in alerts) {
    if (a.status == 'active') {
      active.add(a);
      continue;
    }
    final ts = DateTime.tryParse(a.createdAt)?.toLocal();
    if (ts != null &&
        ts.year == ref.year &&
        ts.month == ref.month &&
        ts.day == ref.day) {
      todayRest.add(a);
    }
  }
  if (active.length >= maxItems) return active;
  final remaining = maxItems - active.length;
  return [...active, ...todayRest.take(remaining)];
}

class GuardianDashboardScreen extends StatefulWidget {
  final VoidCallback? onLoggedOut;
  const GuardianDashboardScreen({super.key, this.onLoggedOut});

  @override
  State<GuardianDashboardScreen> createState() =>
      _GuardianDashboardScreenState();
}

class _GuardianDashboardScreenState extends State<GuardianDashboardScreen>
    with WidgetsBindingObserver {
  int _tabIndex = 0;
  final _api = ApiService();
  final Set<String> _pendingAddressKeys = <String>{};

  // Item 2: tab-select refresh hooks — the IndexedStack keeps the tabs alive,
  // so without these their data would go stale for the dashboard's lifetime.
  final _activityKey = GlobalKey<ActivityScreenState>();
  final _inboxKey = GlobalKey<NotificationScreenState>();

  /// Live-location state for the currently selected HW. Refetched whenever
  /// the selection changes; never faked — an empty/error state is shown
  /// instead of a placeholder address.
  HWLocation? _hwLocation;
  bool _locLoading = false;
  bool _locUnavailable = false;
  String? _locError;
  String? _locForHwId;

  /// FR-24 reference locations (home/office/hospital/custom) of the selected
  /// HW. Cleared on patient switch: another patient's home on the map would
  /// be a wrong-patient data leak.
  List<SavedLocation> _savedLocations = const [];

  /// FR-21 "status obat hari ini", derived server-side (D3). Kept per selected
  /// HW: never show one patient's doses under another patient's name.
  TodayMedicationStatus? _todayStatus;
  bool _todayLoading = false;
  String? _todayError;
  String? _todayForHwId;

  /// Badge "Live" hanya jika posisi segar; selebihnya tampilkan umur data.
  static const _liveThreshold = Duration(minutes: 5);

  /// Re-fetches the HW position + battery while the dashboard is open; the
  /// HW service posts every ~3 min, so 60 s keeps the view within one cycle.
  static const _refreshEvery = Duration(seconds: 60);
  Timer? _refreshTimer;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    // S-6: only unregister the hook if it is still ours — a replacement
    // dashboard (patient switch rebuilds this screen) may already have
    // re-registered its own instance.
    if (FcmService.onAlertData == _onFcmAlert) {
      FcmService.onAlertData = null;
    }
    super.dispose();
  }

  /// S-6: a foreground Red or Yellow Alert must refresh the emergency state
  /// right away, without waiting for the periodic refresh (FR-21 "sesaat
  /// setelah menerima notifikasi Red Alert").
  void _onFcmAlert(Map<String, String> data) {
    if (data['type'] != 'sos' && data['type'] != 'yellow_alert') return;
    final id = context.read<GuardianProvider>().selectedHeartWarriorId;
    if (!mounted || id == null) return;
    context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: id);
  }

  /// Reloads everything the Beranda shows for [heartWarriorId]. Used by
  /// pull-to-refresh, app resume and the periodic timer.
  Future<void> _refreshAll(String heartWarriorId) async {
    await Future.wait([
      context
          .read<EmergencyProvider>()
          .fetchAlerts(heartWarriorId: heartWarriorId),
      _loadLocation(heartWarriorId),
      _loadToday(heartWarriorId),
    ]);
  }

  /// An SOS push that arrived while the app was in the background is drawn by
  /// the OS, and onMessage never runs; without this the Red Alert panel only
  /// appeared after the app was closed and reopened.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final id = context.read<GuardianProvider>().selectedHeartWarriorId;
    if (id != null) _refreshAll(id);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FcmService.onAlertData = _onFcmAlert;
    // Item 2: badge source. Tab-select refreshes live in _selectTab.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<GuardianNotificationProvider>().load();
    });
    _refreshTimer = Timer.periodic(_refreshEvery, (_) {
      final id = _todayForHwId ?? _locForHwId;
      if (!mounted || id == null) return;
      if (!_locLoading) _loadLocation(id);
      _loadToday(id);
      // Safety net when a push is lost or delayed: the alert state is never
      // older than one refresh period while the dashboard is open.
      context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: id);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final guardianProvider = context.read<GuardianProvider>();
      await guardianProvider.fetchHeartWarriors();
      if (!mounted) return;
      final selectedId = guardianProvider.selectedHeartWarriorId;
      if (selectedId != null) {
        context
            .read<EmergencyProvider>()
            .fetchAlerts(heartWarriorId: selectedId);
        _loadLocation(selectedId);
        _loadToday(selectedId);
      }
      // Re-registers on every open, not just first login — the token can
      // rotate; backend UPDATE is idempotent (docs/FCM_STATUS.md item 3).
      await FcmService(_api).initialize();
    });
  }

  Future<void> _loadLocation(String heartWarriorId) async {
    final switched = _locForHwId != heartWarriorId;
    _locForHwId = heartWarriorId;
    setState(() {
      // Never show the previous HW's position/battery/locations under a new
      // selection: another patient's home is a wrong-patient data leak.
      if (switched) {
        _hwLocation = null;
        _savedLocations = const [];
      }
      _locLoading = true;
      _locError = null;
      _locUnavailable = false;
    });
    // FR-24 markers ride on the existing location refresh (no new timer).
    // Failure there must never hide the HW position, hence fire-and-forget.
    unawaited(_loadSavedLocations(heartWarriorId));
    try {
      final resp = await _api.get(
          '/guardian/heart-warrior-location?heart_warrior_id=$heartWarriorId');
      if (!mounted || _locForHwId != heartWarriorId) return;
      setState(() {
        _hwLocation = HWLocation.fromJson(resp);
        _locLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || _locForHwId != heartWarriorId) return;
      setState(() {
        // 404 = HW belum pernah mengirim lokasi; bukan error.
        _locUnavailable = e.statusCode == 404;
        _locError = _locUnavailable ? null : 'Gagal memuat lokasi.';
        _locLoading = false;
      });
    }
  }

  /// FR-24: reference locations of the selected HW, drawn as map markers.
  /// Called from [_loadLocation] so both datasets share the 60 s refresh.
  Future<void> _loadSavedLocations(String heartWarriorId) async {
    try {
      final resp = await _api
          .get('/guardian/saved-locations?heart_warrior_id=$heartWarriorId');
      final list = resp['data'] as List? ?? const [];
      if (!mounted || _locForHwId != heartWarriorId) return;
      setState(() {
        _savedLocations = list
            .map((e) => SavedLocation.fromJson(e as Map<String, dynamic>))
            .toList();
      });
    } catch (e) {
      // Marker data is additive; a failed fetch degrades to the HW pin only.
      debugPrint('saved locations fetch failed: $e');
      if (!mounted || _locForHwId != heartWarriorId) return;
      setState(() => _savedLocations = const []);
    }
  }

  /// FR-21: today's dose status for the selected HW. The backend derives
  /// pending/missed at read time, so this card must be refetched, not cached
  /// beyond the current selection.
  Future<void> _loadToday(String heartWarriorId) async {
    final switched = _todayForHwId != heartWarriorId;
    _todayForHwId = heartWarriorId;
    if (!mounted) return;
    setState(() {
      // A patient switch must never leave the previous HW's doses on screen.
      if (switched) _todayStatus = null;
      _todayLoading = _todayStatus == null;
      _todayError = null;
    });
    try {
      final status =
          await context.read<MedicationProvider>().fetchToday(heartWarriorId);
      if (!mounted || _todayForHwId != heartWarriorId) return;
      setState(() {
        _todayStatus = status;
        _todayLoading = false;
      });
    } catch (_) {
      if (!mounted || _todayForHwId != heartWarriorId) return;
      setState(() {
        _todayError = 'Gagal memuat status obat.';
        _todayLoading = false;
      });
    }
  }

  String _patientDisplayName(GuardianProvider guardianProvider) =>
      guardianProvider.selected?.fullName ?? 'Heart Warrior';

  @override
  Widget build(BuildContext context) {
    final guardianProvider = context.watch<GuardianProvider>();
    final selectedId = guardianProvider.selectedHeartWarriorId;

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: selectedId == null
            ? Center(
                child: guardianProvider.loading
                    ? const CircularProgressIndicator(
                        color: ValerionTheme.refTeal)
                    : const Text(
                        'Belum ada Heart Warrior yang terhubung.',
                        style: TextStyle(
                            fontSize: 16, color: ValerionTheme.mutedText),
                      ),
              )
            : Column(
                children: [
                  Expanded(
                    child: IndexedStack(
                      index: _tabIndex,
                      children: [
                        _buildBerandaTab(guardianProvider, selectedId),
                        ActivityScreen(
                          key: _activityKey,
                          heartWarriorId: selectedId,
                          savedLocations: _savedLocations,
                        ),
                        NotificationScreen(
                          key: _inboxKey,
                          onOpenBeranda: _handleOpenBerandaFromNotification,
                        ),
                        ProfileScreen(
                          hwName: guardianProvider.selected?.fullName,
                          hwLinked: guardianProvider.heartWarriors.isNotEmpty,
                          onLoggedOut: widget.onLoggedOut,
                        ),
                      ],
                    ),
                  ),
                  _buildBottomNav(),
                ],
              ),
      ),
    );
  }

  Widget _buildBerandaTab(
      GuardianProvider guardianProvider, String heartWarriorId) {
    final emergency = context.watch<EmergencyProvider>();
    final isPatientSafe =
        emergency.alerts.where((a) => a.status == 'active').isEmpty;
    final activeRedAlerts = emergency.alerts
        .where((a) => a.isRedAlert && a.status == 'active')
        .toList();
    final activeYellowAlerts = emergency.alerts
        .where((a) => a.isYellowAlert && a.status == 'active')
        .toList();

    return Column(
      children: [
        _buildHeader(guardianProvider),
        Expanded(
          // Pull down to reload alerts, location and today's doses on demand.
          child: RefreshIndicator(
            color: ValerionTheme.refTeal,
            onRefresh: () => _refreshAll(heartWarriorId),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  if (activeRedAlerts.isNotEmpty)
                    _buildFirstAidPanel(
                        activeRedAlerts.first, guardianProvider),
                  if (activeYellowAlerts.isNotEmpty)
                    _buildYellowAlertBanner(
                        activeYellowAlerts.first, guardianProvider),
                  if (activeRedAlerts.isEmpty &&
                      activeYellowAlerts.isEmpty) ...[
                    _buildStatusCard(isPatientSafe),
                    const SizedBox(height: 16),
                  ],
                  _buildLocationCard(heartWarriorId),
                  const SizedBox(height: 16),
                  _buildMedicationTodayCard(guardianProvider, heartWarriorId),
                  const SizedBox(height: 16),
                  _buildActivityList(heartWarriorId),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(GuardianProvider guardianProvider) {
    final battery = _hwLocation?.batteryLevel;
    final low = battery != null && battery <= 15;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Memantau',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        color: ValerionTheme.mutedText)),
                _buildPatientSelector(guardianProvider),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: ValerionTheme.white,
              borderRadius: BorderRadius.circular(24),
              boxShadow: ValerionTheme.softShadow,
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
                    size: 26),
                const SizedBox(width: 6),
                Text(battery == null ? '-' : '$battery%',
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: ValerionTheme.darkText)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Below the "Valerion Guardian" title: a plain label when the Guardian has
  /// only one linked HW, or a dropdown to switch between them (up to the cap
  /// of 3) when there's more than one.
  Widget _buildPatientSelector(GuardianProvider guardianProvider) {
    final warriors = guardianProvider.heartWarriors;
    const nameStyle = TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
        color: ValerionTheme.darkText);
    if (warriors.length <= 1) {
      return Text(_patientDisplayName(guardianProvider),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle);
    }
    return DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: guardianProvider.selectedHeartWarriorId,
        isExpanded: true,
        dropdownColor: ValerionTheme.white,
        borderRadius: BorderRadius.circular(20),
        iconEnabledColor: ValerionTheme.refTeal,
        iconSize: 32,
        style: nameStyle,
        items: warriors
            .map((h) => DropdownMenuItem(
                  value: h.heartWarriorId,
                  child: Text(h.fullName,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ))
            .toList(),
        onChanged: (id) {
          if (id == null) return;
          guardianProvider.selectHeartWarrior(id);
          context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: id);
          _loadLocation(id);
          _loadToday(id);
        },
      ),
    );
  }

  // FR-21: First aid panel on Red Alert
  Widget _buildFirstAidPanel(alert, GuardianProvider guardianProvider) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ValerionTheme.coralRed,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
              color: ValerionTheme.coralRed.withValues(alpha: 0.3),
              blurRadius: 12,
              spreadRadius: 2)
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning, color: Colors.white, size: 28),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'RED ALERT - TINDAKAN DARURAT',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${alert.alertLabel} terdeteksi pada ${alert.createdAt}',
            style: TextStyle(
                fontSize: 16, color: Colors.white.withValues(alpha: 0.9)),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('PANDUAN PERTOLONGAN PERTAMA:',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.white)),
                SizedBox(height: 8),
                _FirstAidStep(step: '1', text: 'Tetap tenang dan jangan panik'),
                _FirstAidStep(step: '2', text: 'Hubungi Heart Warrior segera'),
                _FirstAidStep(
                    step: '3',
                    text: 'Jika tidak ada respons, hubungi ambulans (119)'),
                _FirstAidStep(
                    step: '4', text: 'Periksa pernapasan dan denyut nadi'),
                _FirstAidStep(
                    step: '5',
                    text: 'Jangan memindahkan jika ada cedera leher/punggung'),
                _FirstAidStep(
                    step: '6', text: 'Catat lokasi terakhir dari GPS'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                context.read<EmergencyProvider>().acknowledgeAlert(alert.id,
                    heartWarriorId: guardianProvider.selectedHeartWarriorId);
              },
              icon: const Icon(Icons.check_circle),
              label: const Text('TANDAI SUDAH DITINDAKLANJUTI',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: ValerionTheme.coralRed,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildYellowAlertBanner(
      EmergencyAlert alert, GuardianProvider guardianProvider) {
    final symptom = alert.symptomReported.trim();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFD99A00), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Color(0xFFFDE68A),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.warning_amber_rounded,
                    color: Color(0xFF92400E), size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('YELLOW ALERT',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 2),
                    Text(
                        '${_patientDisplayName(guardianProvider)} melaporkan gejala pra-sinkop',
                        style: const TextStyle(
                            fontSize: 15,
                            height: 1.35,
                            color: ValerionTheme.darkText)),
                    if (symptom.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Keluhan: "$symptom"',
                        style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: ValerionTheme.darkText),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                try {
                  await context.read<EmergencyProvider>().acknowledgeAlert(
                      alert.id,
                      heartWarriorId: guardianProvider.selectedHeartWarriorId);
                } catch (_) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Gagal menandai peringatan. Coba lagi.')),
                  );
                }
              },
              icon: const Icon(Icons.check_circle_outline, size: 20),
              label: const Text('TANDAI SUDAH DICEK',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(64, 48),
                backgroundColor: ValerionTheme.white,
                foregroundColor: ValerionTheme.darkText,
                side: const BorderSide(color: Color(0xFFD99A00), width: 1.2),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(bool isPatientSafe) {
    // Reference green sampled #7CB342; bg uses the darkened refGreenDark so
    // the white 22px-bold title clears 3:1 and the darkText subtitle ~4.6:1.
    // On the danger (coral) branch the subtitle stays white for the same
    // reason — darkText on coralRed is only ~3.7:1.
    final subtitleColor = isPatientSafe ? ValerionTheme.darkText : Colors.white;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color:
            isPatientSafe ? ValerionTheme.refGreenDark : ValerionTheme.coralRed,
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                shape: BoxShape.circle),
            child: Icon(isPatientSafe ? Icons.check_circle : Icons.warning,
                size: 40, color: Colors.white),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Status HW: ${isPatientSafe ? "AMAN" : "PERLU PERHATIAN"}',
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.white),
                ),
                Text(
                  isPatientSafe
                      ? 'Semua kondisi terpantau baik'
                      : 'Ada aktivitas yang perlu dicek',
                  style: TextStyle(fontSize: 18, color: subtitleColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Live GPS card backed by GET /guardian/heart-warrior-location.
  /// Reloads when the selected HW changes. Shows loading / unavailable /
  /// error states explicitly — never a placeholder address, and the "Live"
  /// badge only when updated_at is within [_liveThreshold].
  Widget _buildLocationCard(String heartWarriorId) {
    if (heartWarriorId != _locForHwId && !_locLoading) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _loadLocation(heartWarriorId));
    }

    final loc = _hwLocation;
    final fresh = loc != null &&
        DateTime.now().difference(loc.updatedAt) <= _liveThreshold;

    String badgeText;
    Color badgeColor;
    if (_locLoading && loc == null) {
      badgeText = 'Memuat…';
      badgeColor = ValerionTheme.mutedText;
    } else if (loc == null) {
      badgeText = 'Belum ada data';
      badgeColor = ValerionTheme.mutedText;
    } else if (fresh) {
      badgeText = '● Live';
      badgeColor = ValerionTheme.sageGreen;
    } else {
      badgeText = 'Terakhir dilihat ${_relativeTime(loc.updatedAt)}';
      badgeColor = ValerionTheme.warningYellow;
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(
              children: [
                const Icon(Icons.location_on,
                    color: ValerionTheme.refTeal, size: 24),
                const SizedBox(width: 8),
                const Expanded(
                    child: Text('Lokasi Real-time',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ValerionTheme.darkText))),
                Text(badgeText,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: badgeColor)),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: ValerionTheme.white,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
            ),
            child: _buildLocationBody(loc),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationBody(HWLocation? loc) {
    final saved = _savedLocations;
    if (_locLoading && loc == null && saved.isEmpty) {
      return const SizedBox(
        height: 160,
        child: Center(
            child: CircularProgressIndicator(color: ValerionTheme.refTeal)),
      );
    }
    if (_locError != null) {
      return SizedBox(
        height: 160,
        child: Center(
          child: Text(_locError!,
              style: const TextStyle(
                  fontSize: 16, color: ValerionTheme.mutedText)),
        ),
      );
    }
    if (loc == null && saved.isEmpty) {
      return const SizedBox(
        height: 160,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.location_off, color: ValerionTheme.mutedText, size: 40),
            SizedBox(height: 8),
            Text('Lokasi belum tersedia',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: ValerionTheme.darkText)),
            Text('HW belum mengirim lokasi',
                style: TextStyle(fontSize: 14, color: ValerionTheme.mutedText)),
          ],
        ),
      );
    }
    // Without a reported HW position the map still opens on the first saved
    // location, so the FR-24 markers remain reachable.
    final target = loc != null
        ? LatLng(loc.latitude, loc.longitude)
        : LatLng(saved.first.latitude, saved.first.longitude);
    final hwName = _patientDisplayName(context.read<GuardianProvider>());
    final resolvedAddress = loc?.address?.trim() ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // OpenStreetMap tile preview: full-bleed between header and text;
        // tapping opens external Google Maps directions when HW location exists.
        SizedBox(
          height: 160,
          width: double.infinity,
          child: GestureDetector(
            onTap: loc != null ? () => _openDirections(loc) : null,
            child: Stack(
              children: [
                FlutterMap(
                  key: ValueKey(
                    'osm_${_locForHwId}_${target.latitude.toStringAsFixed(5)}_${target.longitude.toStringAsFixed(5)}',
                  ),
                  options: MapOptions(
                    initialCenter: target,
                    initialZoom: 16,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.none,
                    ),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: osmTileUrlTemplate,
                      userAgentPackageName: osmUserAgentPackageName,
                    ),
                    MarkerLayer(
                      markers: [
                        for (final l in saved)
                          Marker(
                            point: LatLng(l.latitude, l.longitude),
                            width: 34,
                            height: 34,
                            child: buildOsmMarkerPin(
                              color: savedLocationColor(l.category),
                              icon: savedLocationIcon(l.category),
                              tooltip:
                                  '${l.name} (${savedLocationLabel(l.category)})',
                              size: 32,
                            ),
                          ),
                        if (loc != null)
                          Marker(
                            point: target,
                            width: 42,
                            height: 42,
                            child: buildOsmMarkerPin(
                              color: ValerionTheme.refTeal,
                              icon: Icons.person_pin_circle_rounded,
                              tooltip: hwName,
                              size: 40,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                buildOsmAttributionBadge(),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
          child: Column(
            children: [
              Text(
                  loc != null
                      ? (resolvedAddress.isNotEmpty
                          ? resolvedAddress
                          : '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}')
                      : 'Lokasi HW belum tersedia',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: ValerionTheme.darkText)),
              if (loc != null)
                Text('Diperbarui ${_relativeTime(loc.updatedAt)}',
                    style: const TextStyle(
                        fontSize: 14, color: ValerionTheme.mutedText))
              else
                const Text('Peta menampilkan lokasi rujukan tersimpan',
                    style: TextStyle(
                        fontSize: 14, color: ValerionTheme.mutedText)),
            ],
          ),
        ),
        if (loc != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: () => _openDirections(loc),
                icon: const Icon(Icons.directions, size: 24),
                label: const Text('NAVIGASI KE LOKASI HW',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ValerionTheme.refTeal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Buka Google Maps mode arah (direction) di app Maps eksternal.
  /// Dipakai Guardian saat perlu cepat mencapai HW (mis. lansia kabur) —
  /// URL `dir` langsung menawarkan rute, bukan sekadar pin.
  Future<void> _openDirections(HWLocation loc) async {
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&destination=${loc.latitude},${loc.longitude}'
        '&travelmode=driving');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Tidak bisa membuka Google Maps.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Tidak bisa membuka Google Maps.')));
      }
    }
  }

  String _relativeTime(DateTime ts) {
    final age = DateTime.now().difference(ts);
    if (age.inMinutes < 1) return 'baru saja';
    if (age.inMinutes < 60) return '${age.inMinutes} mnt lalu';
    if (age.inHours < 24) return '${age.inHours} jam lalu';
    return '${age.inDays} hari lalu';
  }

  /// FR-21 "status obat hari ini". Same lazy-load-on-build pattern as the
  /// location card: a changed selection schedules a fetch after this frame.
  /// Tapping opens the Guardian medication screen so the schedule can be fixed.
  Widget _buildMedicationTodayCard(
      GuardianProvider guardianProvider, String heartWarriorId) {
    if (heartWarriorId != _todayForHwId && !_todayLoading) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _loadToday(heartWarriorId));
    }

    final st = _todayStatus;
    String summary;
    String? detail;
    Color accent;
    IconData icon;

    if (_todayError != null && st == null) {
      summary = _todayError!;
      accent = ValerionTheme.mutedText;
      icon = Icons.error_outline;
    } else if (st == null || _todayLoading) {
      summary = 'Memuat status obat…';
      accent = ValerionTheme.mutedText;
      icon = Icons.medication_outlined;
    } else if (st.isEmpty) {
      summary = 'Belum ada jadwal obat';
      accent = ValerionTheme.mutedText;
      icon = Icons.medication_outlined;
    } else if (st.missed > 0) {
      summary = '${st.missed} dosis terlewat hari ini';
      accent = ValerionTheme.coralRed;
      icon = Icons.warning_amber_rounded;
    } else if (st.pending == 0) {
      summary = 'Semua obat hari ini sudah diminum';
      accent = ValerionTheme.sageGreen;
      icon = Icons.check_circle_outline;
    } else {
      summary = '${st.taken} dari ${st.total} dosis sudah diminum';
      accent = ValerionTheme.refTeal;
      icon = Icons.medication;
    }

    if (st != null && !st.isEmpty) {
      final next = st.nextPending;
      final slot = next ?? st.slots.last;
      final time = DateFormat('HH:mm').format(slot.slotAt);
      final label = '${slot.medicationName} ${slot.dose}'.trim();
      detail = next != null
          ? 'Berikutnya $time — $label'
          : 'Terakhir $time — $label';
    }

    return TactileTap(
      onTap: () => _openMedicationScreen(guardianProvider, heartWarriorId),
      borderRadius: BorderRadius.circular(16),
      child: Ink(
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
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle),
              child: Icon(icon, color: accent, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Obat Hari Ini',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: ValerionTheme.darkText)),
                  const SizedBox(height: 4),
                  Text(summary,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: accent)),
                  if (detail != null) ...[
                    const SizedBox(height: 2),
                    Text(detail,
                        style: const TextStyle(
                            fontSize: 14, color: ValerionTheme.mutedText)),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: ValerionTheme.mutedText),
          ],
        ),
      ),
    );
  }

  Future<void> _openMedicationScreen(
      GuardianProvider guardianProvider, String heartWarriorId) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GuardianMedicationScreen(
        heartWarriorId: heartWarriorId,
        heartWarriorName: _patientDisplayName(guardianProvider),
      ),
    ));
    // Doses may have been edited while the screen was open.
    if (mounted) _loadToday(heartWarriorId);
  }

  void _ensureBerandaAddress(double lat, double lng) {
    if (findNearbySavedLocation(lat, lng, _savedLocations) != null) return;
    if (AddressResolver.instance.peek(lat, lng) != null) return;
    final key = AddressResolver.cacheKey(lat, lng);
    if (!_pendingAddressKeys.add(key)) return;
    AddressResolver.instance.resolve(lat, lng).then((addr) {
      _pendingAddressKeys.remove(key);
      if (addr != null && mounted) {
        setState(() {});
      }
    });
  }

  Widget _buildActivityList(String heartWarriorId) {
    final emergency = context.watch<EmergencyProvider>();
    final visibleAlerts = filterBerandaTodayAlerts(emergency.alerts);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ValerionTheme.neumorphicShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: Row(
              children: [
                const Icon(Icons.timeline,
                    color: ValerionTheme.refTeal, size: 24),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Aktivitas Hari Ini',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: ValerionTheme.darkText)),
                ),
                TextButton(
                  onPressed: () => _selectTab(1),
                  child: const Text('Lihat semua'),
                ),
              ],
            ),
          ),
          if (visibleAlerts.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Text('Belum ada aktivitas hari ini.',
                  style:
                      TextStyle(fontSize: 16, color: ValerionTheme.mutedText)),
            ),
          ...visibleAlerts.map((a) {
            final isDanger = a.isRedAlert;
            final hasLoc = a.latitude != null && a.longitude != null;
            if (hasLoc) {
              _ensureBerandaAddress(a.latitude!, a.longitude!);
            }
            final timeLabel = formatAlertTimestamp(a.createdAt);
            final locHint = resolveListLocationLabel(
              latitude: a.latitude,
              longitude: a.longitude,
              savedLocations: _savedLocations,
              resolvedAddress: hasLoc
                  ? AddressResolver.instance.peek(a.latitude!, a.longitude!)
                  : null,
            );

            return TactileTap(
              onTap: () => showSosLocationDetailSheet(
                context,
                title: a.alertLabel,
                status: a.status,
                createdAtLabel: timeLabel,
                isRedAlert: a.isRedAlert,
                isYellowAlert: a.isYellowAlert,
                latitude: a.latitude,
                longitude: a.longitude,
                batteryLevel: a.batteryLevel,
                symptomReported: a.symptomReported,
                savedLocations: _savedLocations,
                onAcknowledge: a.status == 'active'
                    ? () => context.read<EmergencyProvider>().acknowledgeAlert(
                        a.id,
                        heartWarriorId: heartWarriorId)
                    : null,
              ),
              child: Ink(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  border: Border(
                      top: BorderSide(
                          color: ValerionTheme.border.withValues(alpha: 0.5))),
                  color: isDanger
                      ? ValerionTheme.coralRed.withValues(alpha: 0.05)
                      : ValerionTheme.white,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isDanger
                            ? ValerionTheme.coralRed
                            : a.isYellowAlert
                                ? ValerionTheme.warningYellow
                                : ValerionTheme.sageGreen
                                    .withValues(alpha: 0.15),
                      ),
                      child: Icon(
                        isDanger
                            ? Icons.warning
                            : a.isYellowAlert
                                ? Icons.warning_amber_rounded
                                : Icons.check_circle,
                        color: isDanger
                            ? Colors.white
                            : a.isYellowAlert
                                ? Colors.white
                                : ValerionTheme.sageGreen,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            a.alertLabel,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: isDanger
                                  ? ValerionTheme.coralRed
                                  : ValerionTheme.darkText,
                            ),
                          ),
                          Text(
                            locHint == null
                                ? timeLabel
                                : '$timeLabel • $locHint',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14, color: ValerionTheme.mutedText),
                          ),
                        ],
                      ),
                    ),
                    if (a.status == 'active')
                      Container(
                        margin: const EdgeInsets.only(right: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDanger
                              ? ValerionTheme.coralRed.withValues(alpha: 0.15)
                              : ValerionTheme.sageGreen.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Aktif',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDanger
                                ? ValerionTheme.coralRed
                                : ValerionTheme.sageGreen,
                          ),
                        ),
                      ),
                    const Icon(Icons.chevron_right,
                        color: ValerionTheme.mutedText),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildBottomNav() {
    final inbox = context.watch<GuardianNotificationProvider>();
    return GuardianNavBar(
      currentIndex: _tabIndex,
      unreadBadgeCount: inbox.unreadCount,
      onTabSelected: _selectTab,
      items: const [
        GuardianNavBarItem(icon: Icons.home, label: 'Beranda'),
        GuardianNavBarItem(icon: Icons.timeline, label: 'Aktivitas'),
        GuardianNavBarItem(icon: Icons.notifications, label: 'Notifikasi'),
        GuardianNavBarItem(icon: Icons.person, label: 'Profil'),
      ],
    );
  }

  /// Phase C5: switches to the specific Heart Warrior referenced by a
  /// notification before opening Beranda. If that HW is no longer linked,
  /// warns the Guardian instead of displaying another patient's dashboard.
  void _handleOpenBerandaFromNotification(String? hwId) {
    final guardianProvider = context.read<GuardianProvider>();
    if (hwId != null && hwId.isNotEmpty) {
      final stillLinked = guardianProvider.heartWarriors
          .any((h) => h.heartWarriorId == hwId);
      if (!stillLinked) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Heart Warrior ini sudah tidak terhubung.'),
          ),
        );
        return;
      }
      if (guardianProvider.selectedHeartWarriorId != hwId) {
        guardianProvider.selectHeartWarrior(hwId);
        context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: hwId);
        _loadLocation(hwId);
        _loadToday(hwId);
      }
    }
    _selectTab(0);
  }

  /// Item 2: switching tabs refreshes the stale-prone tabs. The IndexedStack
  /// keeps both screens alive, so their initState fetches would otherwise
  /// never run again for the dashboard's lifetime.
  void _selectTab(int index) {
    setState(() => _tabIndex = index);
    switch (index) {
      case 1:
        _activityKey.currentState?.refresh();
      case 2:
        // One GET per tab selection: refresh() already routes through
        // GuardianNotificationProvider.load(), which both refreshes the tab
        // and re-syncs the badge. The explicit second load() that used to
        // sit here issued a duplicate GET (self-review finding #1).
        _inboxKey.currentState?.refresh();
    }
  }
}

class _FirstAidStep extends StatelessWidget {
  final String step;
  final String text;
  const _FirstAidStep({required this.step, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
                color: Colors.white, shape: BoxShape.circle),
            child: Center(
              child: Text(step,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: ValerionTheme.coralRed)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 14, color: Colors.white))),
        ],
      ),
    );
  }
}
