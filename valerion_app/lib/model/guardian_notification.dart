class GuardianNotification {
  final String id;
  final String hwId;
  final String hwName;
  final String type;
  final String title;
  final String detail;
  final DateTime createdAt;
  final DateTime? readAt;

  GuardianNotification({
    required this.id,
    this.hwId = '',
    this.hwName = '',
    required this.type,
    required this.title,
    required this.detail,
    required this.createdAt,
    this.readAt,
  });

  factory GuardianNotification.fromJson(Map<String, dynamic> json) {
    return GuardianNotification(
      id: (json['id'] as String? ?? '').trim(),
      hwId: (json['hw_id'] as String? ?? '').trim(),
      hwName: (json['hw_name'] as String? ?? '').trim(),
      type: json['type'] ?? '',
      title: json['title'] ?? '',
      detail: json['detail'] ?? '',
      createdAt: DateTime.tryParse(json['created_at'] ?? '')?.toLocal() ??
          DateTime.now(),
      readAt: json['read_at'] != null ? DateTime.tryParse(json['read_at']) : null,
    );
  }

  bool get isUnread => readAt == null;
}

/// A dose slot whose grace window elapsed without confirmation. Derived on the
/// server at read time (decision D3); it is not an event, cannot be marked
/// read, and does not count toward the unread badge (FR-08).
class DerivedMissedDose {
  final String scheduleId;
  final String heartWarriorId;
  final String hwName;
  final String medicationName;
  final DateTime slotAt;

  DerivedMissedDose({
    required this.scheduleId,
    required this.heartWarriorId,
    this.hwName = '',
    required this.medicationName,
    required this.slotAt,
  });

  factory DerivedMissedDose.fromJson(Map<String, dynamic> json) {
    return DerivedMissedDose(
      scheduleId: json['schedule_id'] ?? '',
      heartWarriorId: json['heart_warrior_id'] ?? '',
      hwName: (json['hw_name'] as String? ?? '').trim(),
      medicationName: json['medication_name'] ?? '',
      slotAt: DateTime.tryParse(json['slot_at'] ?? '')?.toLocal() ??
          DateTime.now(),
    );
  }
}

/// The Guardian inbox response. [unreadCount] comes from the server and counts
/// stored events only, so the badge can reach zero even when a dose was missed.
class GuardianNotificationFeed {
  final List<GuardianNotification> data;
  final List<DerivedMissedDose> derived;
  final int unreadCount;

  GuardianNotificationFeed({
    required this.data,
    required this.derived,
    required this.unreadCount,
  });

  factory GuardianNotificationFeed.fromJson(Map<String, dynamic> json) {
    final data = (json['data'] as List? ?? [])
        .map((e) =>
            GuardianNotification.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final derived = (json['derived'] as List? ?? [])
        .map((e) =>
            DerivedMissedDose.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    return GuardianNotificationFeed(
      data: data,
      derived: derived,
      unreadCount: json['unread_count'] as int? ??
          data.where((n) => n.isUnread).length,
    );
  }
}
