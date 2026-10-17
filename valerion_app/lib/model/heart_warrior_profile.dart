/// The HW's own profile, returned by GET /heart-warrior/profile. Health
/// fields (age, diagnosis, address) are filled by the Guardian, never by the
/// HW (AGENTS.md <medalert>: Guardian owns health data).
class HeartWarriorProfile {
  final String fullName;
  final int? age;
  final String? primaryDiagnosis;
  final String? homeAddress;
  final List<String> comorbidities;
  final List<String> allergies;
  final DateTime? pairedAt;

  const HeartWarriorProfile({
    required this.fullName,
    this.age,
    this.primaryDiagnosis,
    this.homeAddress,
    this.comorbidities = const [],
    this.allergies = const [],
    this.pairedAt,
  });

  factory HeartWarriorProfile.fromJson(Map<String, dynamic> json) {
    return HeartWarriorProfile(
      fullName: json['full_name'] ?? '',
      age: (json['age'] as num?)?.toInt(),
      primaryDiagnosis: json['primary_diagnosis'] as String?,
      homeAddress: json['home_address'] as String?,
      // Defensive default to [] — null here means either an older server
      // (pre migration-013) or a HW row created before that migration ran.
      comorbidities: (json['comorbidities'] as List?)?.cast<String>() ?? [],
      allergies: (json['allergies'] as List?)?.cast<String>() ?? [],
      pairedAt: json['paired_at'] != null
          ? DateTime.tryParse(json['paired_at'] as String)
          : null,
    );
  }
}
