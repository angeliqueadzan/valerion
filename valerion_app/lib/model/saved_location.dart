class SavedLocation {
  final String id;
  final String name;
  final String category;
  final double latitude;
  final double longitude;
  final DateTime createdAt;

  SavedLocation({
    required this.id,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.createdAt,
  });

  factory SavedLocation.fromJson(Map<String, dynamic> json) {
    return SavedLocation(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      category: json['category'] ?? 'custom',
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      createdAt: DateTime.tryParse(json['created_at'] ?? '') ?? DateTime.now(),
    );
  }
}

/// Latest reported GPS position of one Heart Warrior (one row of the
/// backend hw_locations table). Returned by
/// GET /api/v1/guardian/heart-warrior-location.
class HWLocation {
  final double latitude;
  final double longitude;
  final DateTime updatedAt;

  /// HW battery 0..100; null when the HW never reported one.
  final int? batteryLevel;

  /// Reverse-geocoded address, or null whenever the backend couldn't resolve
  /// one (no key, API error, no result). Always fall back to
  /// latitude/longitude when this is null — never block display on it.
  final String? address;

  HWLocation({
    required this.latitude,
    required this.longitude,
    required this.updatedAt,
    this.batteryLevel,
    this.address,
  });

  factory HWLocation.fromJson(Map<String, dynamic> json) {
    return HWLocation(
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      batteryLevel: (json['battery_level'] as num?)?.toInt(),
      address: json['address'] as String?,
      updatedAt:
          DateTime.tryParse(json['updated_at'] ?? '') ?? DateTime.now(),
    );
  }
}
