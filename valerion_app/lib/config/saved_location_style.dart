import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Marker hue per saved-location category (FR-24). Uses the built-in Google
/// hues so no image asset is added to the APK.
double savedLocationHue(String category) => switch (category) {
      'home' => BitmapDescriptor.hueGreen,
      'office' => BitmapDescriptor.hueBlue,
      'hospital' => BitmapDescriptor.hueRed,
      _ => BitmapDescriptor.hueYellow,
    };

/// Indonesian label shown in the marker info window, matching the wording in
/// `saved_locations_screen.dart`.
String savedLocationLabel(String category) => switch (category) {
      'home' => 'Rumah',
      'office' => 'Kantor',
      'hospital' => 'Rumah Sakit',
      _ => 'Lainnya',
    };
