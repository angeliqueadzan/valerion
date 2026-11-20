/// FR-21 "status obat hari ini": one scheduled slot with the status the backend
/// derived at read time (decision D3 — `missed` is never a stored row).
class TodayDose {
  final String scheduleId;
  final String medicationName;
  final String dose;
  final DateTime slotAt;

  /// on_time | late | missed | pending
  final String status;

  const TodayDose({
    required this.scheduleId,
    required this.medicationName,
    required this.dose,
    required this.slotAt,
    required this.status,
  });

  bool get isConfirmed => status == 'on_time' || status == 'late';

  factory TodayDose.fromJson(Map<String, dynamic> json) {
    return TodayDose(
      scheduleId: json['schedule_id'] ?? '',
      medicationName: json['medication_name'] ?? '',
      dose: json['dose'] ?? '',
      slotAt: DateTime.tryParse(json['slot_at']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      status: json['status'] ?? 'pending',
    );
  }
}

/// Response of `GET /medications/today` for the selected Heart Warrior.
class TodayMedicationStatus {
  /// YYYY-MM-DD, server-local.
  final String date;
  final List<TodayDose> slots;

  final int taken;
  final int late;
  final int missed;
  final int pending;
  final int total;

  const TodayMedicationStatus({
    required this.date,
    required this.slots,
    required this.taken,
    required this.late,
    required this.missed,
    required this.pending,
    required this.total,
  });

  bool get isEmpty => total == 0;

  /// The next slot that has not happened yet, or null when none is left.
  TodayDose? get nextPending {
    for (final s in slots) {
      if (s.status == 'pending') return s;
    }
    return null;
  }

  factory TodayMedicationStatus.fromJson(Map<String, dynamic> json) {
    final slots = (json['slots'] as List? ?? [])
        .map((e) => TodayDose.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final raw = (json['summary'] as Map?) ?? const {};
    final summary = <String, int>{};
    raw.forEach((k, v) => summary[k.toString()] = (v as num?)?.toInt() ?? 0);

    // Fall back to counting the slots if an older backend omits the summary.
    int count(bool Function(TodayDose) test) => slots.where(test).length;
    final takenFallback = count((d) => d.isConfirmed);
    final missedFallback = count((d) => d.status == 'missed');
    final pendingFallback = count((d) => d.status == 'pending');

    return TodayMedicationStatus(
      date: json['date']?.toString() ?? '',
      slots: slots,
      taken: summary['taken'] ?? takenFallback,
      late: summary['late'] ?? count((d) => d.status == 'late'),
      missed: summary['missed'] ?? missedFallback,
      pending: summary['pending'] ?? pendingFallback,
      total: summary['total'] ?? slots.length,
    );
  }
}
