/// Mirrors the backend `emergency_alerts` row. Both Red (SOS / fall) and
/// Yellow alerts arrive through this type, distinguished by [alertLevel].
///
/// [createdAt] is kept as the raw server string — the recovered
/// dashboard_screen.dart renders it directly in a Text widget.
///
/// [latitude]/[longitude] are null when the HW had no GPS fix at trigger
/// time — the backend now stores that honestly as NULL instead of a (0,0)
/// placeholder (see reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md,
/// item B3). Never default these to 0 — that is exactly the bug this fixed.
class EmergencyAlert {
  final String id;
  final String heartWarriorId;
  final String alertType; // sos_manual | sos_auto_voice | fall_detected | yellow_alert
  final String alertLevel; // red | yellow
  final double? latitude;
  final double? longitude;
  final String status; // active | acknowledged | resolved
  final String symptomReported;
  final int batteryLevel;
  final String createdAt;

  const EmergencyAlert({
    required this.id,
    required this.heartWarriorId,
    required this.alertType,
    required this.alertLevel,
    this.latitude,
    this.longitude,
    this.status = 'active',
    this.symptomReported = '',
    this.batteryLevel = 0,
    this.createdAt = '',
  });

  bool get isRedAlert => alertLevel == 'red';
  bool get isYellowAlert => alertLevel == 'yellow';

  /// Human label used in the Guardian activity feed.
  String get alertLabel {
    switch (alertType) {
      case 'fall_detected':
        return 'Jatuh Terdeteksi';
      case 'yellow_alert':
        return 'Yellow Alert';
      case 'sos_auto_voice':
        return 'SOS Suara';
      case 'sos_manual':
      default:
        return isYellowAlert ? 'Yellow Alert' : 'SOS Darurat';
    }
  }

  factory EmergencyAlert.fromJson(Map<String, dynamic> json) {
    return EmergencyAlert(
      id: json['id'] ?? '',
      heartWarriorId: json['heart_warrior_id'] ?? '',
      alertType: json['alert_type'] ?? 'sos_manual',
      alertLevel: json['alert_level'] ?? 'red',
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      status: json['status'] ?? 'active',
      symptomReported: json['symptom_reported'] ?? '',
      batteryLevel: (json['battery_level'] as num?)?.toInt() ?? 0,
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}
