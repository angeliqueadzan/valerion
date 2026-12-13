class ActivityItem {
  final String id;
  final String type;
  final String title;
  final String detail;
  final String status;
  final int? batteryLevel;
  final double? latitude;
  final double? longitude;
  final DateTime timestamp;

  ActivityItem({
    this.id = '',
    required this.type,
    required this.title,
    required this.detail,
    this.status = '',
    this.batteryLevel,
    this.latitude,
    this.longitude,
    required this.timestamp,
  });

  factory ActivityItem.fromJson(Map<String, dynamic> json) {
    return ActivityItem(
      id: (json['id'] as String? ?? '').trim(),
      type: json['type'] ?? '',
      title: json['title'] ?? '',
      detail: json['detail'] ?? '',
      status: (json['status'] as String? ?? '').trim(),
      batteryLevel: (json['battery_level'] as num?)?.toInt(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      timestamp: DateTime.tryParse(json['timestamp'] ?? '')?.toLocal() ??
          DateTime.now(),
    );
  }

  bool get hasLocation => latitude != null && longitude != null;

  /// Only SOS / fall_detected rows originate from `emergency_alerts` and can
  /// be acknowledged via PUT /emergency/alerts/:id/status. Yellow alert rows
  /// come from `yellow_alert_logs` with a different ID space (Plan F2).
  bool get canAcknowledge =>
      (type == 'sos' || type == 'fall_detected') &&
      status == 'active' &&
      id.isNotEmpty;

  // 'fall_cancelled' (a fall detection the patient dismissed, FR-05) is
  // deliberately in neither set: no SOS was sent and nothing is active, so it
  // must not be coloured as danger or warning.
  bool get isDanger => type == 'sos' || type == 'fall_detected';
  bool get isWarning => type == 'yellow_alert' || type == 'missed_dose';
}
