class GuardianNotification {
  final String id;
  final String type;
  final String title;
  final String detail;
  final DateTime createdAt;
  final DateTime? readAt;

  GuardianNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.detail,
    required this.createdAt,
    this.readAt,
  });

  factory GuardianNotification.fromJson(Map<String, dynamic> json) {
    return GuardianNotification(
      id: json['id'] ?? '',
      type: json['type'] ?? '',
      title: json['title'] ?? '',
      detail: json['detail'] ?? '',
      createdAt: DateTime.tryParse(json['created_at'] ?? '') ?? DateTime.now(),
      readAt: json['read_at'] != null ? DateTime.tryParse(json['read_at']) : null,
    );
  }

  bool get isUnread => readAt == null;
}
