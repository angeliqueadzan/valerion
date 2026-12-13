import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../config/saved_location_style.dart';
import '../../config/theme.dart';

/// Tap-to-pick helper for the saved-location form (S-12, FR-24). Replaces
/// typing decimal coordinates by hand. Pops the chosen [LatLng], or null when
/// the Guardian backs out without picking anything.
class LocationPickerScreen extends StatefulWidget {
  final LatLng initialTarget;

  const LocationPickerScreen({super.key, required this.initialTarget});

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  LatLng? _picked;

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(title: const Text('Pilih Titik di Peta')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    options: MapOptions(
                      initialCenter: widget.initialTarget,
                      initialZoom: 16,
                      onTap: (_, position) =>
                          setState(() => _picked = position),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: osmTileUrlTemplate,
                        userAgentPackageName: osmUserAgentPackageName,
                      ),
                      if (picked != null)
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: picked,
                              width: 40,
                              height: 40,
                              child: buildOsmMarkerPin(
                                color: ValerionTheme.coralRed,
                                icon: Icons.place_rounded,
                                size: 38,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  buildOsmAttributionBadge(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    picked == null
                        ? 'Ketuk peta untuk menandai lokasi.'
                        : '${picked.latitude.toStringAsFixed(6)}, '
                            '${picked.longitude.toStringAsFixed(6)}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 15, color: ValerionTheme.darkText),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: picked == null
                          ? null
                          : () => Navigator.pop(context, picked),
                      child: const Text('PAKAI TITIK INI',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
