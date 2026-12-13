import 'package:geolocator/geolocator.dart';

import '../model/saved_location.dart';
import 'api_service.dart';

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

/// Formats a list-row location label with strict priority (Plan E2):
///   1. Nearby saved location (<= 150 m) -> "Dekat <name>"
///   2. Reverse-geocoded street address -> "<address>"
///   3. Coordinates present, no address yet -> "Lokasi tercatat"
/// Raw decimal coordinates are reserved for the detail bottom sheet, never rows.
String? resolveListLocationLabel({
  required double? latitude,
  required double? longitude,
  required List<SavedLocation> savedLocations,
  String? resolvedAddress,
}) {
  if (latitude == null || longitude == null) return null;
  final nearby = findNearbySavedLocation(latitude, longitude, savedLocations);
  if (nearby != null) return 'Dekat ${nearby.name}';
  final trimmed = resolvedAddress?.trim() ?? '';
  if (trimmed.isNotEmpty) return trimmed;
  return 'Lokasi tercatat';
}

/// Shared reverse-geocoding resolver backed by `GET /guardian/reverse-geocode`.
///
/// Design invariants (Plan E1 & E4):
/// - Keys coordinates at 4 decimal places (~11 m) so nearby rows hit the cache.
/// - Coalesces concurrent in-flight requests for the same key into one HTTP call.
/// - Only caches non-empty resolved addresses; empty/failed responses are never
///   cached permanently so a retry succeeds once connectivity or upstream returns.
/// - Bounded to [_maxEntries] entries (FIFO eviction) so long sessions cannot
///   grow memory unboundedly.
class AddressResolver {
  static const int _maxEntries = 256;

  static AddressResolver instance = AddressResolver();

  final ApiService _api;
  final Map<String, String> _cache = <String, String>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  AddressResolver({ApiService? api}) : _api = api ?? ApiService();

  static String cacheKey(double lat, double lng) =>
      '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';

  /// Synchronous cache lookup so list items can render without flicker.
  String? peek(double lat, double lng) => _cache[cacheKey(lat, lng)];

  /// Resolves a street address for ([lat], [lng]), reusing cached results and
  /// deduplicating concurrent requests for the same 4-decimal cell.
  Future<String?> resolve(double lat, double lng, {ApiService? api}) {
    final key = cacheKey(lat, lng);
    final cached = _cache[key];
    if (cached != null) return Future<String?>.value(cached);

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final client = api ?? _api;
    final future = _fetch(key, lat, lng, client);
    _inFlight[key] = future;
    return future;
  }

  Future<String?> _fetch(
    String key,
    double lat,
    double lng,
    ApiService client,
  ) async {
    try {
      final resp =
          await client.get('/guardian/reverse-geocode?lat=$lat&lng=$lng');
      final addr = (resp['address'] as String? ?? '').trim();
      if (addr.isEmpty) return null;
      if (_cache.length >= _maxEntries && !_cache.containsKey(key)) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = addr;
      return addr;
    } catch (_) {
      return null;
    } finally {
      _inFlight.remove(key);
    }
  }

  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }
}
