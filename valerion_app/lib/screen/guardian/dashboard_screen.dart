import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/theme.dart';
import '../../provider/emergency_provider.dart';
import '../../service/api_service.dart';
import 'activity_screen.dart';
import 'notification_screen.dart';
import 'profile_screen.dart';

class GuardianDashboardScreen extends StatefulWidget {
  final String patientName;
  final VoidCallback? onLoggedOut;
  const GuardianDashboardScreen(
      {super.key, this.patientName = 'Pak Budi', this.onLoggedOut});

  @override
  State<GuardianDashboardScreen> createState() =>
      _GuardianDashboardScreenState();
}

class _GuardianDashboardScreenState extends State<GuardianDashboardScreen> {
  final _api = ApiService();
  int _tabIndex = 0;
  String? _hwName;
  bool _hwLinked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<EmergencyProvider>().fetchAlerts();
    });
    _loadPairingStatus();
  }

  Future<void> _loadPairingStatus() async {
    try {
      final status = await _api.get('/pairing/status');
      if (!mounted) return;
      setState(() {
        _hwLinked = status['paired'] == true;
        _hwName = status['full_name'] as String?;
      });
    } catch (_) {}
  }

  String get _patientDisplayName => _hwName ?? widget.patientName;

  final _activities = [
    {'time': '08:00', 'event': 'Amlodipine - Tepat Waktu', 'type': 'safe'},
    {'time': '10:30', 'event': 'Cek Gula Darah - 110 mg/dL', 'type': 'safe'},
    {'time': '12:00', 'event': 'Lisinopril - Tepat Waktu', 'type': 'safe'},
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  _buildBerandaTab(),
                  const ActivityScreen(),
                  const NotificationScreen(),
                  ProfileScreen(
                    hwName: _hwName,
                    hwLinked: _hwLinked,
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

  Widget _buildBerandaTab() {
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
        _buildHeader(emergency),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                if (activeRedAlerts.isNotEmpty)
                  _buildFirstAidPanel(activeRedAlerts.first),
                if (activeYellowAlerts.isNotEmpty)
                  _buildYellowAlertBanner(activeYellowAlerts.first),
                _buildStatusCard(isPatientSafe),
                const SizedBox(height: 16),
                _buildLocationCard(),
                const SizedBox(height: 16),
                _buildActivityList(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(EmergencyProvider emergency) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      color: ValerionTheme.deepTeal,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Valerion Guardian',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              Text('Memantau: $_patientDisplayName',
                  style: TextStyle(
                      fontSize: 18,
                      color: Colors.white.withValues(alpha: 0.8))),
              Text('Baterai: ${emergency.batteryLevel}%',
                  style: TextStyle(
                      fontSize: 14,
                      color: Colors.white.withValues(alpha: 0.7))),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                const Icon(Icons.battery_std, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text('${emergency.batteryLevel}%',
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

  // FR-14: First aid panel on Red Alert
  Widget _buildFirstAidPanel(alert) {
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
                context.read<EmergencyProvider>().acknowledgeAlert(alert.id);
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

  Widget _buildYellowAlertBanner(alert) {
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
                Text('$_patientDisplayName melaporkan gejala pra-sinkop',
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: isPatientSafe ? ValerionTheme.sageGreen : ValerionTheme.coralRed,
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
          Column(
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
                style: TextStyle(
                    fontSize: 18, color: Colors.white.withValues(alpha: 0.9)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationCard() {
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
                Text('● Live',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: ValerionTheme.sageGreen)),
              ],
            ),
          ),
          Container(
            height: 160,
            decoration: BoxDecoration(
              color: ValerionTheme.sageGreen.withValues(alpha: 0.1),
              borderRadius:
                  const BorderRadius.vertical(bottom: Radius.circular(16)),
            ),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                        color: ValerionTheme.coralRed, shape: BoxShape.circle),
                    child: const Icon(Icons.location_on,
                        color: Colors.white, size: 24),
                  ),
                  const SizedBox(height: 8),
                  const Text('Jl. Sudirman No. 123',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: ValerionTheme.darkText)),
                  const Text('Jakarta Selatan',
                      style: TextStyle(
                          fontSize: 14, color: ValerionTheme.mutedText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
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
          ..._activities.map((a) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                    top: BorderSide(
                        color: ValerionTheme.border.withValues(alpha: 0.5))),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ValerionTheme.sageGreen.withValues(alpha: 0.15),
                    ),
                    child: const Icon(Icons.check_circle,
                        color: ValerionTheme.sageGreen, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a['event'] as String,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w500)),
                        Text(a['time'] as String,
                            style: const TextStyle(
                                fontSize: 14, color: ValerionTheme.mutedText)),
                      ],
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
