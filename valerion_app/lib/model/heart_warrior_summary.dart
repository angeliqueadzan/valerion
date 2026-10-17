/// One row of a Guardian's linked-HW list, returned by
/// GET /guardian/heart-warriors. A Guardian may have up to 3 linked HWs.
class HeartWarriorSummary {
  final String heartWarriorId;
  final String fullName;
  final DateTime? pairedAt;

  HeartWarriorSummary({
    required this.heartWarriorId,
    required this.fullName,
    this.pairedAt,
  });

  factory HeartWarriorSummary.fromJson(Map<String, dynamic> json) {
    return HeartWarriorSummary(
      heartWarriorId: json['heart_warrior_id'] ?? '',
      fullName: json['full_name'] ?? '',
      pairedAt: json['paired_at'] != null
          ? DateTime.tryParse(json['paired_at'] as String)
          : null,
    );
  }
}
