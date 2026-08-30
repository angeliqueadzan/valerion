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

  bool get isDanger => type == 'sos' || type == 'fall_detected';
  bool get isWarning => type == 'yellow_alert' || type == 'missed_dose';
}
