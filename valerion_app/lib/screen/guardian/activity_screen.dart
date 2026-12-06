import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../model/guardian_activity.dart';
import '../../service/api_service.dart';
import '../../widget/ios_widgets.dart';
import '../../widget/neumorphic_widgets.dart';
import 'alert_location_sheet.dart';

/// Guardian's full historical activity log for the linked HW — the archive
/// view, as opposed to the Beranda tab's today-only snapshot.
class ActivityScreen extends StatefulWidget {
  final String heartWarriorId;
  const ActivityScreen({super.key, required this.heartWarriorId});

  @override
  ActivityScreenState createState() => ActivityScreenState();
}

/// Public so the dashboard can trigger a refresh when the tab is selected
/// (item 2: the IndexedStack keeps tabs alive, so their data would otherwise
/// go stale for the whole dashboard lifetime).
class ActivityScreenState extends State<ActivityScreen> {
  final _api = ApiService();
  String _period = 'today';
  bool _loading = true;
  String? _error;
  List<ActivityItem> _items = [];

  static const _periods = [
    {'value': 'today', 'label': 'Hari Ini'},
    {'value': 'week', 'label': 'Minggu Ini'},
    {'value': 'month', 'label': 'Bulan Ini'},
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ActivityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The dashboard keeps this screen alive in an IndexedStack, so switching
    // the selected HW reuses this State — reload for the newly selected one.
    if (oldWidget.heartWarriorId != widget.heartWarriorId) {
      _load();
    }
  }

  /// Reloads the log for the currently selected period + HW (item 2).
  Future<void> refresh() => _load();

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await _api.get(
          '/guardian/activity-log?period=$_period&heart_warrior_id=${widget.heartWarriorId}');
      final list = resp['data'] as List? ?? [];
      if (!mounted) return;
      setState(() {
        _items = list
            .map((e) => ActivityItem.fromJson(e as Map<String, dynamic>))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat aktivitas.';
        _loading = false;
      });
    }
  }

  IconData _iconFor(ActivityItem item) {
    switch (item.type) {
      case 'sos':
        return Icons.warning;
      case 'fall_detected':
        return Icons.airline_seat_flat;
      case 'fall_cancelled':
        // Neutral icon on purpose (FR-05): the patient dismissed the
        // detection and no SOS was sent. `undo` reads as "cancelled", not as
        // "protected" and not as an error.
        return Icons.undo;
      case 'yellow_alert':
        return Icons.warning_amber_rounded;
      case 'missed_dose':
        return Icons.medication_outlined;
      case 'medication':
        return Icons.medication;
      default:
        return Icons.circle;
    }
  }

  Color _colorFor(ActivityItem item) {
    if (item.isDanger) return ValerionTheme.coralRed;
    if (item.isWarning) return ValerionTheme.warningYellow;
    // Neutral, not success: a cancelled fall is a safety event to review
    // (FR-05), not a compliance win. Green would read as "all good".
    if (item.type == 'fall_cancelled') return ValerionTheme.mutedText;
    return ValerionTheme.sageGreen;
  }

  String _formatTimestamp(DateTime ts) {
    final now = DateTime.now();
    final isToday =
        ts.year == now.year && ts.month == now.month && ts.day == now.day;
    if (isToday) return DateFormat('HH:mm').format(ts);
    return DateFormat('d MMM, HH:mm', 'id_ID').format(ts);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const LargeTitleHeader(title: 'Aktivitas'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: _periods.map((p) {
              final isSelected = _period == p['value'];
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TactileTap(
                  onTap: () {
                    if (_period == p['value']) return;
                    setState(() => _period = p['value']!);
                    _load();
                  },
                  borderRadius: BorderRadius.circular(20),
                  // NFR-04: tap target must be >= 48 dp. Vertical padding
                  // alone gave ~44 dp (14 sp label + 2 x 10), so the chip is
                  // pinned to an explicit 48 dp box and the label is centred
                  // inside it. The 14 sp font is untouched.
                  child: SizedBox(
                    height: 48,
                    child: Ink(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? ValerionTheme.refTeal
                            : ValerionTheme.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow:
                            isSelected ? null : ValerionTheme.neumorphicShadow,
                      ),
                      child: Center(
                        child: Text(
                          p['label']!,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isSelected
                                ? Colors.white
                                : ValerionTheme.darkText,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(
                  child:
                      CircularProgressIndicator(color: ValerionTheme.refTeal))
              : _error != null
                  ? Center(
                      child: Text(_error!,
                          style: const TextStyle(
                              color: ValerionTheme.coralRedDark, fontSize: 16)))
                  : _items.isEmpty
                      ? const Center(
                          child: Text(
                            'Tidak ada aktivitas pada periode ini',
                            style: TextStyle(
                                fontSize: 16, color: ValerionTheme.mutedText),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          itemCount: _items.length,
                          itemBuilder: (context, i) {
                            final item = _items[i];
                            final color = _colorFor(item);
                            final tappable = item.hasLocation ||
                                item.type == 'sos' ||
                                item.type == 'fall_detected';
                            final card = Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: ValerionTheme.white,
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: ValerionTheme.neumorphicShadow,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                        color: color.withValues(alpha: 0.15),
                                        shape: BoxShape.circle),
                                    child: Icon(_iconFor(item),
                                        color: color, size: 24),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(item.title,
                                                  style: const TextStyle(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: ValerionTheme
                                                          .darkText)),
                                            ),
                                            Text(
                                                _formatTimestamp(
                                                    item.timestamp),
                                                style: const TextStyle(
                                                    fontSize: 13,
                                                    color: ValerionTheme
                                                        .mutedText)),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(item.detail,
                                            style: const TextStyle(
                                                fontSize: 14,
                                                color:
                                                    ValerionTheme.mutedText)),
                                      ],
                                    ),
                                  ),
                                  if (tappable)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4, top: 12),
                                      child: Icon(Icons.chevron_right,
                                          color: ValerionTheme.mutedText),
                                    ),
                                ],
                              ),
                            );
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: tappable
                                  ? InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () => showSosLocationDetailSheet(
                                        context,
                                        title: item.title,
                                        status: '',
                                        createdAtLabel: formatAlertTimestamp(
                                            item.timestamp.toIso8601String()),
                                        isRedAlert: item.isDanger,
                                        isYellowAlert:
                                            item.type == 'yellow_alert',
                                        latitude: item.latitude,
                                        longitude: item.longitude,
                                      ),
                                      child: card,
                                    )
                                  : card,
                            );
                          },
                        ),
        ),
      ],
    );
  }
}
