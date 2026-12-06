import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/saved_location_style.dart';
import '../../config/theme.dart';
import '../../model/saved_location.dart';
import '../../service/api_service.dart';

/// Formats an ISO-8601 server timestamp into readable local Indonesian text,
/// falling back to [raw] when unparseable. Pure (needs no intl locale init).
String formatAlertTimestamp(String raw) {
  final parsed = DateTime.tryParse(raw)?.toLocal();
  if (parsed == null) return raw;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
  ];
  final hh = parsed.hour.toString().padLeft(2, '0');
  final mm = parsed.minute.toString().padLeft(2, '0');
  return '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}, $hh:$mm';
}

/// Returns the closest [SavedLocation] within 150 m of ([lat], [lng]), or null.
SavedLocation? findNearbySavedLocation(
  double lat,
  double lng,
  List<SavedLocation> savedLocations,
) {
  SavedLocation? best;
  var bestDist = 150.0;
  for (final l in savedLocations) {
    final d = Geolocator.distanceBetween(lat, lng, l.latitude, l.longitude);
    if (d <= bestDist) {
      bestDist = d;
      best = l;
    }
  }
  return best;
}

/// Opens a bottom sheet showing full alert details, recorded GPS map pin,
/// reverse-geocoded street address, and Google Maps navigation action.
/// Shared between Guardian Beranda and Aktivitas tabs.
Future<void> showSosLocationDetailSheet(
  BuildContext context, {
  required String title,
  required String status,
  required String createdAtLabel,
  required bool isRedAlert,
  required bool isYellowAlert,
  required double? latitude,
  required double? longitude,
  int batteryLevel = 0,
  String symptomReported = '',
  List<SavedLocation> savedLocations = const [],
  Future<void> Function()? onAcknowledge,
  ApiService? api,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _AlertLocationSheet(
      title: title,
      status: status,
      createdAtLabel: createdAtLabel,
      isRedAlert: isRedAlert,
      isYellowAlert: isYellowAlert,
      latitude: latitude,
      longitude: longitude,
      batteryLevel: batteryLevel,
      symptomReported: symptomReported,
      savedLocations: savedLocations,
      onAcknowledge: onAcknowledge,
      api: api ?? ApiService(),
    ),
  );
}

class _AlertLocationSheet extends StatefulWidget {
  final String title;
  final String status;
  final String createdAtLabel;
  final bool isRedAlert;
  final bool isYellowAlert;
  final double? latitude;
  final double? longitude;
  final int batteryLevel;
  final String symptomReported;
  final List<SavedLocation> savedLocations;
  final Future<void> Function()? onAcknowledge;
  final ApiService api;

  const _AlertLocationSheet({
    required this.title,
    required this.status,
    required this.createdAtLabel,
    required this.isRedAlert,
    required this.isYellowAlert,
    required this.latitude,
    required this.longitude,
    required this.batteryLevel,
    required this.symptomReported,
    required this.savedLocations,
    required this.onAcknowledge,
    required this.api,
  });

  @override
  State<_AlertLocationSheet> createState() => _AlertLocationSheetState();
}

class _AlertLocationSheetState extends State<_AlertLocationSheet> {
  static final Map<String, String> _addressCache = {};

  String? _address;
  bool _loadingAddress = false;
  bool _acknowledging = false;

  @override
  void initState() {
    super.initState();
    _resolveAddress();
  }

  Future<void> _resolveAddress() async {
    final lat = widget.latitude;
    final lng = widget.longitude;
    if (lat == null || lng == null) return;

    final cacheKey = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    final cached = _addressCache[cacheKey];
    if (cached != null) {
      setState(() => _address = cached.isEmpty ? null : cached);
      return;
    }

    setState(() => _loadingAddress = true);
    try {
      final resp = await widget.api
          .get('/guardian/reverse-geocode?lat=$lat&lng=$lng');
      final addr = (resp['address'] as String? ?? '').trim();
      _addressCache[cacheKey] = addr;
      if (!mounted) return;
      setState(() {
        _address = addr.isEmpty ? null : addr;
        _loadingAddress = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingAddress = false);
    }
  }

  Future<void> _openMaps(double lat, double lng) async {
    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&destination=$lat,$lng&travelmode=driving');
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak bisa membuka Google Maps.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak bisa membuka Google Maps.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isRedAlert
        ? ValerionTheme.coralRed
        : widget.isYellowAlert
            ? ValerionTheme.warningYellow
            : ValerionTheme.sageGreen;
    final badgeFg = widget.isYellowAlert ? const Color(0xFF92400E) : accent;
    final lat = widget.latitude;
    final lng = widget.longitude;
    final hasLoc = lat != null && lng != null;
    final nearby = hasLoc
        ? findNearbySavedLocation(lat, lng, widget.savedLocations)
        : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: ValerionTheme.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  widget.isRedAlert
                      ? Icons.warning
                      : widget.isYellowAlert
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle,
                  color: badgeFg,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: ValerionTheme.darkText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.createdAtLabel,
                      style: const TextStyle(
                        fontSize: 14,
                        color: ValerionTheme.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.status.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: (widget.status == 'active'
                            ? ValerionTheme.coralRed
                            : ValerionTheme.sageGreen)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    widget.status == 'active' ? 'Aktif' : 'Ditindaklanjuti',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: widget.status == 'active'
                          ? ValerionTheme.coralRed
                          : ValerionTheme.refTeal,
                    ),
                  ),
                ),
            ],
          ),
          if (widget.symptomReported.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                'Gejala dilaporkan: "${widget.symptomReported.trim()}"',
                style: const TextStyle(
                    fontSize: 15, color: ValerionTheme.darkText),
              ),
            ),
          ],
          if (widget.batteryLevel > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.battery_std_rounded,
                    size: 18, color: ValerionTheme.mutedText),
                const SizedBox(width: 6),
                Text(
                  'Baterai saat kejadian: ${widget.batteryLevel}%',
                  style: const TextStyle(
                      fontSize: 14, color: ValerionTheme.mutedText),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (hasLoc) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 180,
                width: double.infinity,
                child: GoogleMap(
                  initialCameraPosition:
                      CameraPosition(target: LatLng(lat, lng), zoom: 16),
                  markers: {
                    Marker(
                      markerId: const MarkerId('sos_point'),
                      position: LatLng(lat, lng),
                      infoWindow: InfoWindow(
                        title: widget.title,
                        snippet: widget.createdAtLabel,
                      ),
                    ),
                    for (final l in widget.savedLocations)
                      Marker(
                        markerId: MarkerId('saved_${l.id}'),
                        position: LatLng(l.latitude, l.longitude),
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                            savedLocationHue(l.category)),
                        infoWindow: InfoWindow(
                          title: l.name,
                          snippet: savedLocationLabel(l.category),
                        ),
                      ),
                  },
                  liteModeEnabled: true,
                  zoomControlsEnabled: false,
                  myLocationButtonEnabled: false,
                  myLocationEnabled: false,
                  scrollGesturesEnabled: false,
                  rotateGesturesEnabled: false,
                  tiltGesturesEnabled: false,
                  zoomGesturesEnabled: false,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ValerionTheme.softWhite,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (nearby != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.place,
                            size: 18, color: ValerionTheme.refTeal),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Dekat ${nearby.name} (${savedLocationLabel(nearby.category)})',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: ValerionTheme.refTeal,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (_loadingAddress)
                    const Text(
                      'Mencari alamat lokasi...',
                      style: TextStyle(
                          fontSize: 15, color: ValerionTheme.mutedText),
                    )
                  else if (_address != null)
                    Text(
                      _address!,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                        color: ValerionTheme.darkText,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Koordinat: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
                    style: const TextStyle(
                        fontSize: 13, color: ValerionTheme.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed: () => _openMaps(lat, lng),
                icon: const Icon(Icons.directions, size: 22),
                label: const Text(
                  'BUKA DI GOOGLE MAPS',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ValerionTheme.refTeal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ] else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ValerionTheme.softWhite,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Row(
                children: [
                  Icon(Icons.location_off,
                      size: 20, color: ValerionTheme.mutedText),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Lokasi GPS tidak tersedia saat peringatan ini dikirim.',
                      style: TextStyle(
                          fontSize: 15, color: ValerionTheme.mutedText),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.status == 'active' && widget.onAcknowledge != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: OutlinedButton.icon(
                onPressed: _acknowledging
                    ? null
                    : () async {
                        setState(() => _acknowledging = true);
                        await widget.onAcknowledge!();
                        if (mounted) Navigator.of(context).pop();
                      },
                icon: const Icon(Icons.check_circle_outline, size: 20),
                label: Text(
                  _acknowledging
                      ? 'MENYIMPAN...'
                      : 'TANDAI SUDAH DITINDAKLANJUTI',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
