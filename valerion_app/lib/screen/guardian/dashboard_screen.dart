import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/theme.dart';
import '../../model/saved_location.dart';
import '../../provider/emergency_provider.dart';
import '../../provider/guardian_provider.dart';
import '../../service/api_service.dart';
import '../../service/fcm_service.dart';
import 'activity_screen.dart';
import 'notification_screen.dart';
import 'profile_screen.dart';

class GuardianDashboardScreen extends StatefulWidget {
  final VoidCallback? onLoggedOut;
  const GuardianDashboardScreen({super.key, this.onLoggedOut});

  @override
  State<GuardianDashboardScreen> createState() =>
      _GuardianDashboardScreenState();
}

class _GuardianDashboardScreenState extends State<GuardianDashboardScreen> {
  int _tabIndex = 0;
  final _api = ApiService();

  /// Live-location state for the currently selected HW. Refetched whenever
  /// the selection changes; never faked — an empty/error state is shown
  /// instead of a placeholder address.
  HWLocation? _hwLocation;
  bool _locLoading = false;
  bool _locUnavailable = false;
  String? _locError;
  String? _locForHwId;

  /// Badge "Live" hanya jika posisi segar; selebihnya tampilkan umur data.
  static const _liveThreshold = Duration(minutes: 5);

  /// Re-fetches the HW position + battery while the dashboard is open; the
  /// HW service posts every ~3 min, so 60 s keeps the view within one cycle.
  static const _refreshEvery = Duration(seconds: 60);
  Timer? _refreshTimer;

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(_refreshEvery, (_) {
      final id = _locForHwId;
      if (mounted && id != null && !_locLoading) _loadLocation(id);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final guardianProvider = context.read<GuardianProvider>();
      await guardianProvider.fetchHeartWarriors();
      if (!mounted) return;
      final selectedId = guardianProvider.selectedHeartWarriorId;
      if (selectedId != null) {
        context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: selectedId);
        _loadLocation(selectedId);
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
      // Never show the previous HW's position/battery under a new selection.
      if (switched) _hwLocation = null;
      _locLoading = true;
      _locError = null;
      _locUnavailable = false;
    });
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
                        color: ValerionTheme.deepTeal)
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
                        ActivityScreen(heartWarriorId: selectedId),
                        const NotificationScreen(),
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
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                if (activeRedAlerts.isNotEmpty)
                  _buildFirstAidPanel(activeRedAlerts.first, guardianProvider),
                if (activeYellowAlerts.isNotEmpty)
                  _buildYellowAlertBanner(
                      activeYellowAlerts.first, guardianProvider),
                _buildStatusCard(isPatientSafe),
                const SizedBox(height: 16),
                _buildLocationCard(heartWarriorId),
                const SizedBox(height: 16),
                _buildActivityList(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(GuardianProvider guardianProvider) {
    final battery = _hwLocation?.batteryLevel;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      color: ValerionTheme.refNavy,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Valerion Guardian',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: Colors.white)),
                _buildPatientSelector(guardianProvider),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                const Icon(Icons.battery_std, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text(battery == null ? '-' : '$battery%',
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white)),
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
    if (warriors.length <= 1) {
      return Text('Memantau: ${_patientDisplayName(guardianProvider)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              TextStyle(fontSize: 18, color: Colors.white.withValues(alpha: 0.8)));
    }
    return DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: guardianProvider.selectedHeartWarriorId,
        dropdownColor: ValerionTheme.refNavy,
        iconEnabledColor: Colors.white,
        style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.9)),
        items: warriors
            .map((h) => DropdownMenuItem(
                  value: h.heartWarriorId,
                  child: Text('Memantau: ${h.fullName}'),
                ))
            .toList(),
        onChanged: (id) {
          if (id == null) return;
          guardianProvider.selectHeartWarrior(id);
          context.read<EmergencyProvider>().fetchAlerts(heartWarriorId: id);
        },
      ),
    );
  }

  // FR-14: First aid panel on Red Alert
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
                context.read<EmergencyProvider>().acknowledgeAlert(
                    alert.id,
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

  Widget _buildYellowAlertBanner(alert, GuardianProvider guardianProvider) {
    // White text on warningYellow measured 2.20:1 — a severe WCAG fail on a
    // mid-severity emergency banner. darkText on warningYellow measures
    // 6.72:1 (WCAG relative-luminance formula, verified). A visible border
    // also gives the banner a defined tactile edge instead of a flat color
    // block (reports-history/audit/2026-09-11_23-06_senior-friendly-ui-review.md).
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ValerionTheme.warningYellow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ValerionTheme.darkText, width: 2),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: ValerionTheme.darkText, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('YELLOW ALERT',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: ValerionTheme.darkText)),
                Text(
                    '${_patientDisplayName(guardianProvider)} melaporkan gejala pra-sinkop',
                    style: const TextStyle(
                        fontSize: 14, color: ValerionTheme.darkText)),
              ],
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
    final subtitleColor =
        isPatientSafe ? ValerionTheme.darkText : Colors.white;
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
                     color: ValerionTheme.deepTeal, size: 24),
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
              decoration: BoxDecoration(
                color: ValerionTheme.sageGreen.withValues(alpha: 0.1),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(16)),
              ),
              child: _buildLocationBody(loc),
            ),
         ],
       ),
     );
   }
  Widget _buildLocationBody(HWLocation? loc) {
    if (_locLoading && loc == null) {
      return const SizedBox(
        height: 160,
        child: Center(
            child:
                CircularProgressIndicator(color: ValerionTheme.deepTeal)),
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
    if (loc == null) {
      return const SizedBox(
        height: 160,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.location_off,
                color: ValerionTheme.mutedText, size: 40),
            SizedBox(height: 8),
            Text('Lokasi belum tersedia',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: ValerionTheme.darkText)),
            Text('HW belum mengirim lokasi',
                style: TextStyle(
                    fontSize: 14, color: ValerionTheme.mutedText)),
          ],
        ),
      );
    }
    final target = LatLng(loc.latitude, loc.longitude);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Lite map: full-bleed between header and coordinate text; tiles
        // may fail (invalid key / offline) but the text below still
        // renders, so the position is never lost.
        SizedBox(
          height: 160,
          width: double.infinity,
          child: GoogleMap(
              key: ValueKey(_locForHwId),
              initialCameraPosition:
                  CameraPosition(target: target, zoom: 16),
              markers: {
                Marker(
                    markerId: const MarkerId('hw'),
                    position: target,
                    infoWindow: InfoWindow(
                        title: _patientDisplayName(
                            context.read<GuardianProvider>()))),
              },
              liteModeEnabled: true,
              zoomControlsEnabled: false,
              myLocationButtonEnabled: false,
              myLocationEnabled: false,
              scrollGesturesEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              zoomGesturesEnabled: false,
            ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
          child: Column(
            children: [
              Text(
                  loc.address ??
                      '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: ValerionTheme.darkText)),
              // Coordinates stay visible even when an address resolved —
              // reverse geocoding is best-effort (backend GeocodingService),
              // never the only way to see where the HW actually is.
              if (loc.address != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                      '${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
                      style: const TextStyle(
                          fontSize: 12, color: ValerionTheme.mutedText)),
                ),
              Text('Diperbarui ${_relativeTime(loc.updatedAt)}',
                  style: const TextStyle(
                      fontSize: 14, color: ValerionTheme.mutedText)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: () => _openDirections(loc),
              icon: const Icon(Icons.directions, size: 24),
              label: const Text('NAVIGASI KE LOKASI HW',
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.deepTeal,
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
    final uri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '&destination=${loc.latitude},${loc.longitude}'
        '&travelmode=driving');
    try {
      final ok = await launchUrl(uri,
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Tidak bisa membuka Google Maps.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Tidak bisa membuka Google Maps.')));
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

  Widget _buildActivityList() {
    final emergency = context.watch<EmergencyProvider>();
    final allAlerts = emergency.alerts;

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
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Row(
              children: [
                Icon(Icons.timeline, color: ValerionTheme.deepTeal, size: 24),
                SizedBox(width: 8),
                Text('Aktivitas Hari Ini',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: ValerionTheme.darkText)),
              ],
            ),
          ),
          if (allAlerts.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Text('Belum ada aktivitas.',
                  style: TextStyle(
                      fontSize: 16, color: ValerionTheme.mutedText)),
            ),
          ...allAlerts.map((a) {
            final isDanger = a.isRedAlert;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                    top: BorderSide(
                        color: ValerionTheme.border.withValues(alpha: 0.5))),
                color: isDanger
                    ? ValerionTheme.coralRed.withValues(alpha: 0.05)
                    : null,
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
                              : ValerionTheme.sageGreen.withValues(alpha: 0.15),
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
                            fontWeight: FontWeight.w500,
                            color: isDanger
                                ? ValerionTheme.coralRed
                                : ValerionTheme.darkText,
                          ),
                        ),
                        Text(a.createdAt,
                            style: const TextStyle(
                                fontSize: 14, color: ValerionTheme.mutedText)),
                      ],
                    ),
                  ),
                  if (a.status == 'active')
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDanger
                            ? ValerionTheme.coralRed.withValues(alpha: 0.15)
                            : ValerionTheme.sageGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        a.status,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDanger
                              ? ValerionTheme.coralRed
                              : ValerionTheme.sageGreen,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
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
          _NavItem(
              icon: Icons.home,
              label: 'Beranda',
              isActive: _tabIndex == 0,
              onTap: () => setState(() => _tabIndex = 0)),
          _NavItem(
              icon: Icons.timeline,
              label: 'Aktivitas',
              isActive: _tabIndex == 1,
              onTap: () => setState(() => _tabIndex = 1)),
          _NavItem(
              icon: Icons.notifications,
              label: 'Notifikasi',
              isActive: _tabIndex == 2,
              onTap: () => setState(() => _tabIndex = 2)),
          _NavItem(
              icon: Icons.person,
              label: 'Profil',
              isActive: _tabIndex == 3,
              onTap: () => setState(() => _tabIndex = 3)),
        ],
      ),
    );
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

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _NavItem(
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
          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  color: isActive
                      ? ValerionTheme.deepTeal
                      : ValerionTheme.mutedText,
                  size: 24),
              const SizedBox(height: 4),
              Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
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
