import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../model/guardian_notification.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  final _api = ApiService();
  bool _loading = true;
  String? _error;
  List<GuardianNotification> _notifications = [];
  List<DerivedMissedDose> _derived = [];

  /// Unread count comes from the server and counts stored events only (FR-08).
  /// Derived missed doses must never hold the badge above zero.
  int _unreadCount = 0;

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
      final resp = await _api.get('/guardian/notifications');
      final feed = GuardianNotificationFeed.fromJson(resp);
      if (!mounted) return;
      setState(() {
        _notifications = feed.data;
        _derived = feed.derived;
        _unreadCount = feed.unreadCount;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat notifikasi.';
        _loading = false;
      });
    }
  }

  Future<void> _markRead(GuardianNotification n) async {
    if (!n.isUnread) return;
    setState(() {
      final i = _notifications.indexOf(n);
      _notifications[i] = GuardianNotification(
        id: n.id,
        type: n.type,
        title: n.title,
        detail: n.detail,
        createdAt: n.createdAt,
        readAt: DateTime.now(),
      );
      if (_unreadCount > 0) _unreadCount--;
    });
    try {
      await _api.patch('/guardian/notifications/${n.id}/read');
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    setState(() {
      _notifications = _notifications
          .map((n) => n.isUnread
              ? GuardianNotification(
                  id: n.id,
                  type: n.type,
                  title: n.title,
                  detail: n.detail,
                  createdAt: n.createdAt,
                  readAt: DateTime.now())
              : n)
          .toList();
      _unreadCount = 0;
    });
    try {
      await _api.patch('/guardian/notifications/read-all');
    } catch (_) {}
  }

  IconData _iconFor(String type) {
    switch (type) {
      case 'sos':
        return Icons.warning;
      case 'yellow_alert':
        return Icons.warning_amber_rounded;
      case 'missed_dose':
        return Icons.medication_outlined;
      case 'low_battery':
        return Icons.battery_alert;
      case 'bantuan':
        return Icons.volunteer_activism;
      case 'monitoring_stopped':
        // FR-26: fall detection is not running on the patient's phone.
        return Icons.shield_outlined;
      default:
        return Icons.notifications;
    }
  }

  Color _colorFor(String type) {
    switch (type) {
      case 'sos':
        return ValerionTheme.coralRed;
      case 'yellow_alert':
        return ValerionTheme.warningYellow;
      case 'missed_dose':
        return ValerionTheme.deepTeal;
      case 'low_battery':
        return ValerionTheme.coralRed;
      case 'bantuan':
        // A call request is informational, not an alarm.
        return ValerionTheme.deepTeal;
      case 'monitoring_stopped':
        // Red like SOS: while this holds, a fall would go undetected.
        return ValerionTheme.coralRed;
      default:
        return ValerionTheme.mutedText;
    }
  }

  String _relativeTime(DateTime ts) {
    final diff = DateTime.now().difference(ts);
    if (diff.inMinutes < 1) return 'Baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    if (diff.inDays == 1) return 'Kemarin';
    if (diff.inDays < 7) return '${diff.inDays} hari lalu';
    return DateFormat('d/M/yyyy').format(ts);
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = _unreadCount;
    final isEmpty = _notifications.isEmpty && _derived.isEmpty;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          color: ValerionTheme.deepTeal,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.notifications,
                      color: Colors.white, size: 28),
                  const SizedBox(width: 12),
                  const Text('Notifikasi',
                      style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white)),
                  if (unreadCount > 0) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                          color: ValerionTheme.coralRed,
                          borderRadius: BorderRadius.circular(12)),
                      child: Text('$unreadCount baru',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                    ),
                  ],
                ],
              ),
              if (unreadCount > 0)
                TextButton(
                  onPressed: _markAllRead,
                  child: const Text('Tandai semua dibaca',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(
                  child:
                      CircularProgressIndicator(color: ValerionTheme.deepTeal))
              : _error != null
                  ? Center(
                      child: Text(_error!,
                          style: const TextStyle(
                              color: ValerionTheme.coralRedDark, fontSize: 16)))
                  : isEmpty
                      ? const Center(
                          child: Text('Tidak ada notifikasi',
                              style: TextStyle(
                                  fontSize: 16,
                                  color: ValerionTheme.mutedText)))
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          children: [
                            if (_derived.isNotEmpty) ..._buildDerivedSection(),
                            for (final n in _notifications) _buildEventCard(n),
                          ],
                        ),
        ),
      ],
    );
  }

  /// "Perlu perhatian hari ini": derived missed doses. Read-only by design —
  /// there is no row to mark read, so the badge cannot be cleared from here.
  List<Widget> _buildDerivedSection() {
    return [
      Row(
        children: [
          const Icon(Icons.medication_outlined,
              size: 18, color: ValerionTheme.warningYellow),
          const SizedBox(width: 8),
          const Text('Perlu perhatian hari ini',
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: ValerionTheme.darkText)),
        ],
      ),
      const SizedBox(height: 8),
      for (final d in _derived)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: ValerionTheme.warningYellow.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: ValerionTheme.warningYellow.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                      color: ValerionTheme.warningYellow.withValues(alpha: 0.18),
                      shape: BoxShape.circle),
                  child: const Icon(Icons.medication_outlined,
                      color: ValerionTheme.warningYellow, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Dosis terlewat: ${d.medicationName}',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: ValerionTheme.darkText)),
                      const SizedBox(height: 4),
                      Text(
                          'Jadwal ${DateFormat('HH:mm').format(d.slotAt)} · ${_relativeTime(d.slotAt)}',
                          style: const TextStyle(
                              fontSize: 13, color: ValerionTheme.mutedText)),
                      const SizedBox(height: 6),
                      const Text(
                          'Akan hilang setelah dosis dikonfirmasi Heart Warrior.',
                          style: TextStyle(
                              fontSize: 12,
                              fontStyle: FontStyle.italic,
                              color: ValerionTheme.mutedText)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: 6),
    ];
  }

  Widget _buildEventCard(GuardianNotification n) {
    final color = _colorFor(n.type);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TactileTap(
        onTap: () => _markRead(n),
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: n.isUnread
                ? ValerionTheme.deepTeal.withValues(alpha: 0.06)
                : ValerionTheme.white,
            borderRadius: BorderRadius.circular(16),
            border: n.isUnread
                ? Border.all(
                    color: ValerionTheme.deepTeal.withValues(alpha: 0.2))
                : null,
            boxShadow: n.isUnread ? null : ValerionTheme.neumorphicShadow,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    shape: BoxShape.circle),
                child: Icon(_iconFor(n.type), color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            n.title,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: n.isUnread
                                  ? FontWeight.bold
                                  : FontWeight.w600,
                              color: ValerionTheme.darkText,
                            ),
                          ),
                        ),
                        if (n.isUnread)
                          Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                                color: ValerionTheme.coralRed,
                                shape: BoxShape.circle),
                          ),
                      ],
                    ),
                    if (n.detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(n.detail,
                          style: const TextStyle(
                              fontSize: 14, color: ValerionTheme.mutedText)),
                    ],
                    const SizedBox(height: 6),
                    Text(_relativeTime(n.createdAt),
                        style: const TextStyle(
                            fontSize: 12, color: ValerionTheme.mutedText)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
