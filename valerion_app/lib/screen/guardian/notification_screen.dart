import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../config/theme.dart';
import '../../model/guardian_notification.dart';
import '../../provider/guardian_notification_provider.dart';
import '../../widget/ios_widgets.dart';
import '../../widget/neumorphic_widgets.dart';

class NotificationScreen extends StatefulWidget {
  final void Function(String? hwId)? onOpenBeranda;
  const NotificationScreen({super.key, this.onOpenBeranda});

  @override
  NotificationScreenState createState() => NotificationScreenState();
}

/// Public so the dashboard can trigger a refresh when the tab is selected
/// (item 2: the IndexedStack keeps tabs alive, so their data would otherwise
/// go stale for the whole dashboard lifetime).
class NotificationScreenState extends State<NotificationScreen> {
  /// Reloads via GuardianNotificationProvider.load() — the single source of
  /// truth shared with the dashboard's unread badge.
  Future<void> refresh() => context.read<GuardianNotificationProvider>().load();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<GuardianNotificationProvider>().load();
    });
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
        return ValerionTheme.refTeal;
      case 'low_battery':
        return ValerionTheme.coralRed;
      case 'bantuan':
        // A call request is informational, not an alarm.
        return ValerionTheme.refTeal;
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

  String _formatFullTimestamp(DateTime ts) {
    const days = [
      'Senin',
      'Selasa',
      'Rabu',
      'Kamis',
      'Jumat',
      'Sabtu',
      'Minggu',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    final local = ts.toLocal();
    final dayName = days[local.weekday - 1];
    final monthName = months[local.month - 1];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$dayName, ${local.day} $monthName ${local.year} • $hh:$mm';
  }

  String _categoryLabel(String type) {
    switch (type) {
      case 'sos':
        return 'SOS Darurat';
      case 'yellow_alert':
        return 'Yellow Alert (Gejala)';
      case 'missed_dose':
        return 'Dosis Terlewat';
      case 'low_battery':
        return 'Baterai Lemah';
      case 'bantuan':
        return 'Permintaan Bantuan';
      case 'monitoring_stopped':
        return 'Pemantauan Terhenti';
      default:
        return 'Notifikasi';
    }
  }

  String? _guidanceFor(String type) {
    switch (type) {
      case 'sos':
        return 'Segera hubungi Heart Warrior dan pantau lokasi di tab Beranda. Jika tidak ada respons, hubungi 119.';
      case 'yellow_alert':
        return 'Tanyakan kondisi Heart Warrior dan pantau apakah gejala membaik atau berlanjut ke darurat.';
      case 'missed_dose':
        return 'Ingatkan Heart Warrior untuk memeriksa dan mengonfirmasi jadwal obat hari ini.';
      case 'low_battery':
        return 'Minta Heart Warrior mengisi daya ponsel agar deteksi jatuh FallGuard tetap aktif.';
      case 'bantuan':
        return 'Heart Warrior meminta Anda untuk menghubungi atau membantunya.';
      case 'monitoring_stopped':
        return 'Deteksi jatuh FallGuard tidak aktif di ponsel Heart Warrior. Minta ia membuka kembali aplikasi Valerion.';
      default:
        return null;
    }
  }

  Future<void> _openEventDetail(GuardianNotification n) async {
    context.read<GuardianNotificationProvider>().markRead(n);
    final color = _colorFor(n.type);
    final badgeFg =
        color == ValerionTheme.warningYellow ? const Color(0xFF92400E) : color;
    final guidance = _guidanceFor(n.type);
    final canOpenBeranda = widget.onOpenBeranda != null &&
        const {
          'sos',
          'yellow_alert',
          'bantuan',
          'low_battery',
          'monitoring_stopped',
        }.contains(n.type);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: ValerionTheme.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(_iconFor(n.type), color: badgeFg, size: 24),
                ),
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _categoryLabel(n.type),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: badgeFg,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              n.title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: ValerionTheme.darkText,
              ),
            ),
            if (n.hwName.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.person_outline_rounded,
                      size: 18, color: ValerionTheme.refTeal),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Pasien: ${n.hwName}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ValerionTheme.refTeal,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '${_formatFullTimestamp(n.createdAt)} (${_relativeTime(n.createdAt)})',
              style: const TextStyle(
                fontSize: 14,
                color: ValerionTheme.mutedText,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: ValerionTheme.softWhite,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                n.detail.isNotEmpty
                    ? n.detail
                    : 'Tidak ada keterangan tambahan.',
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.45,
                  color: ValerionTheme.darkText,
                ),
              ),
            ),
            if (guidance != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ValerionTheme.refTeal.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        color: ValerionTheme.refTeal, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        guidance,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: ValerionTheme.darkText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            if (canOpenBeranda) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    widget.onOpenBeranda!(n.hwId.isEmpty ? null : n.hwId);
                  },
                  child: const Text('LIHAT DI BERANDA'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('TUTUP'),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('TUTUP'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDerivedDetail(DerivedMissedDose d) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: ValerionTheme.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: ValerionTheme.accentAmber.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.medication_outlined,
                      color: ValerionTheme.accentAmber, size: 24),
                ),
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: ValerionTheme.accentAmber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Dosis Obat Terlewat',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ValerionTheme.accentAmber,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              d.medicationName,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: ValerionTheme.darkText,
              ),
            ),
            if (d.hwName.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.person_outline_rounded,
                      size: 18, color: ValerionTheme.refTeal),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Pasien: ${d.hwName}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ValerionTheme.refTeal,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Text(
              'Jadwal: ${_formatFullTimestamp(d.slotAt)} (${_relativeTime(d.slotAt)})',
              style: const TextStyle(
                fontSize: 14,
                color: ValerionTheme.mutedText,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: ValerionTheme.softWhite,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'Heart Warrior belum mengonfirmasi dosis ini melewati batas waktu. Peringatan ini akan hilang otomatis setelah dosis dikonfirmasi.',
                style: TextStyle(
                  fontSize: 16,
                  height: 1.45,
                  color: ValerionTheme.darkText,
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (widget.onOpenBeranda != null &&
                d.heartWarriorId.isNotEmpty) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    widget.onOpenBeranda!(d.heartWarriorId);
                  },
                  child: const Text('LIHAT DI BERANDA'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('TUTUP'),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('TUTUP'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inbox = context.watch<GuardianNotificationProvider>();
    final unreadCount = inbox.unreadCount;
    final isEmpty = inbox.data.isEmpty && inbox.derived.isEmpty;

    return Column(
      children: [
        LargeTitleHeader(
          title: 'Notifikasi',
          badge: unreadCount > 0
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                      color: ValerionTheme.refCoralDeep,
                      borderRadius: BorderRadius.circular(14)),
                  child: Text('$unreadCount baru',
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Colors.white)),
                )
              : null,
          trailing: unreadCount > 0
              ? TextButton(
                  onPressed: () =>
                      context.read<GuardianNotificationProvider>().markAllRead(),
                  child: const Text('Baca semua'),
                )
              : null,
        ),
        Expanded(
          child: inbox.loading
              ? const Center(
                  child:
                      CircularProgressIndicator(color: ValerionTheme.refTeal))
              : inbox.error != null
                  ? Center(
                      child: Text(inbox.error!,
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
                            if (inbox.derived.isNotEmpty) ..._buildDerivedSection(inbox.derived),
                            for (final n in inbox.data) _buildEventCard(n),
                          ],
                        ),
        ),
      ],
    );
  }

  /// "Perlu perhatian hari ini": derived missed doses. Read-only by design —
  /// there is no row to mark read, so the badge cannot be cleared from here.
  List<Widget> _buildDerivedSection(List<DerivedMissedDose> derived) {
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
      for (final d in derived)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TactileTap(
            onTap: () => _openDerivedDetail(d),
            borderRadius: BorderRadius.circular(16),
            child: Ink(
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
                        color:
                            ValerionTheme.warningYellow.withValues(alpha: 0.18),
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
                        if (d.hwName.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          _PatientNamePill(name: d.hwName),
                        ],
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
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right_rounded,
                      color: ValerionTheme.placeholder),
                ],
              ),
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
        onTap: () => _openEventDetail(n),
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: n.isUnread
                ? ValerionTheme.refTeal.withValues(alpha: 0.06)
                : ValerionTheme.white,
            borderRadius: BorderRadius.circular(16),
            border: n.isUnread
                ? Border.all(
                    color: ValerionTheme.refTeal.withValues(alpha: 0.2))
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
                    if (n.hwName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _PatientNamePill(name: n.hwName),
                    ],
                    if (n.detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(n.detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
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
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded,
                  color: ValerionTheme.placeholder),
            ],
          ),
        ),
      ),
    );
  }
}

class _PatientNamePill extends StatelessWidget {
  final String name;
  const _PatientNamePill({required this.name});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.person_outline_rounded,
            size: 14, color: ValerionTheme.refTeal),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ValerionTheme.refTeal,
            ),
          ),
        ),
      ],
    );
  }
}
