/// Mirrors the backend `users` row returned by /auth/register, /auth/me and
/// /auth/role.
class User {
  final String id;
  final String phoneNumber;
  final String firebaseUid;
  final String role; // '', 'heart_warrior', 'guardian'
  final String fcmToken;

  const User({
    required this.id,
    required this.phoneNumber,
    this.firebaseUid = '',
    this.role = '',
    this.fcmToken = '',
  });

  bool get hasRole => role.isNotEmpty;
  bool get isHeartWarrior => role == 'heart_warrior';
  bool get isGuardian => role == 'guardian';

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] ?? '',
      phoneNumber: json['phone_number'] ?? '',
      firebaseUid: json['firebase_uid'] ?? '',
      role: json['role'] ?? '',
      fcmToken: json['fcm_token'] ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'phone_number': phoneNumber,
        'firebase_uid': firebaseUid,
        'role': role,
        'fcm_token': fcmToken,
      };
}
