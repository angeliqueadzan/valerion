class ActivityItem {
  final String type;
  final String title;
  final String detail;
  final DateTime timestamp;

  ActivityItem({
    required this.type,
    required this.title,
    required this.detail,
    required this.timestamp,
  });

  factory ActivityItem.fromJson(Map<String, dynamic> json) {
    return ActivityItem(
      type: json['type'] ?? '',
      title: json['title'] ?? '',
      detail: json['detail'] ?? '',
      timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
    );
  }

  // 'fall_cancelled' (a fall detection the patient dismissed, FR-05) is
  // deliberately in neither set: no SOS was sent and nothing is active, so it
  // must not be coloured as danger or warning.
  bool get isDanger => type == 'sos' || type == 'fall_detected';
  bool get isWarning => type == 'yellow_alert' || type == 'missed_dose';
}
