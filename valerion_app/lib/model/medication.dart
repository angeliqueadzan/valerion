/// Mirrors the backend `medication_schedules` row. All schedules are created by
/// the Guardian; the Heart Warrior only confirms doses (AGENTS.md <medalert>).
class MedicationSchedule {
  final String id;
  final String heartWarriorId;
  final String medicationName;
  final String dose;
  final List<String> times; // "HH:MM"
  final String mealTiming; // before_meal | after_meal | with_meal | anytime
  final String fallRiskLevel; // none | low | medium | high

  /// FR-09 "golongan obat": free text, optional. Null when the Guardian never
  /// filled it (the backend stores it encrypted).
  final String? drugClass;

  const MedicationSchedule({
    required this.id,
    required this.heartWarriorId,
    required this.medicationName,
    required this.dose,
    required this.times,
    required this.mealTiming,
    this.fallRiskLevel = 'none',
    this.drugClass,
  });

  String get mealTimingLabel {
    switch (mealTiming) {
      case 'before_meal':
        return 'diminum sebelum makan';
      case 'after_meal':
        return 'diminum sesudah makan';
      case 'with_meal':
        return 'diminum bersama makan';
      default:
        return 'dapat diminum kapan saja';
    }
  }

  factory MedicationSchedule.fromJson(Map<String, dynamic> json) {
    return MedicationSchedule(
      id: json['id'] ?? '',
      heartWarriorId: json['heart_warrior_id'] ?? '',
      medicationName: json['medication_name'] ?? '',
      dose: json['dose'] ?? '',
      times: (json['times'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      mealTiming: json['meal_timing'] ?? 'anytime',
      fallRiskLevel: json['fall_risk_level'] ?? 'none',
      drugClass: (json['drug_class'] as String?)?.trim(),
    );
  }
}

/// One confirmed dose, returned by POST /medications/:id/adherence.
class AdherenceRecord {
  final String id;
  final String medicationScheduleId;
  final String status; // on_time | late | missed
  final String scheduledFor;
  final String recordedAt;

  const AdherenceRecord({
    required this.id,
    required this.medicationScheduleId,
    required this.status,
    this.scheduledFor = '',
    this.recordedAt = '',
  });

  factory AdherenceRecord.fromJson(Map<String, dynamic> json) {
    return AdherenceRecord(
      id: json['id'] ?? '',
      medicationScheduleId: json['medication_schedule_id'] ?? '',
      status: json['status'] ?? '',
      scheduledFor: json['scheduled_for']?.toString() ?? '',
      recordedAt: json['recorded_at']?.toString() ?? '',
    );
  }
}
