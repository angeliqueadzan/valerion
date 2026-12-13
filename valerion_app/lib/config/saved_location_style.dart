import 'package:flutter/material.dart';

import 'theme.dart';

/// Standard OpenStreetMap raster tile endpoint (requires no API key or billing).
const String osmTileUrlTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// User-Agent package identifier sent with OSM tile requests per OSM tile policy.
const String osmUserAgentPackageName = 'id.valerion.app';

/// Marker accent colour per saved-location category (FR-24).
Color savedLocationColor(String category) => switch (category) {
      'home' => ValerionTheme.sageGreen,
      'office' => const Color(0xFF2563EB),
      'hospital' => ValerionTheme.coralRed,
      _ => ValerionTheme.warningYellow,
    };

/// Marker icon per saved-location category (FR-24).
IconData savedLocationIcon(String category) => switch (category) {
      'home' => Icons.home_rounded,
      'office' => Icons.business_rounded,
      'hospital' => Icons.local_hospital_rounded,
      _ => Icons.place_rounded,
    };

/// Indonesian label shown in marker tooltips and location cards, matching
/// `saved_locations_screen.dart`.
String savedLocationLabel(String category) => switch (category) {
      'home' => 'Rumah',
      'office' => 'Kantor',
      'hospital' => 'Rumah Sakit',
      _ => 'Lainnya',
    };

/// Crisp circular pin rendered on FlutterMap MarkerLayer without image assets.
Widget buildOsmMarkerPin({
  required Color color,
  required IconData icon,
  String? tooltip,
  double size = 34,
}) {
  final pin = Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2.5),
      boxShadow: const [
        BoxShadow(
          color: Color(0x40000000),
          blurRadius: 4,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Icon(icon, color: Colors.white, size: size * 0.56),
  );
  if (tooltip == null || tooltip.isEmpty) return pin;
  return Tooltip(message: tooltip, child: pin);
}

/// Compact attribution badge required by OpenStreetMap tile usage guidelines.
Widget buildOsmAttributionBadge() {
  return Align(
    alignment: Alignment.bottomRight,
    child: Container(
      margin: const EdgeInsets.all(6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Text(
        '© OpenStreetMap',
        style: TextStyle(fontSize: 10, color: ValerionTheme.darkText),
      ),
    ),
  );
}
