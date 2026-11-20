import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../provider/emergency_provider.dart';

/// One position result. All-null means "no fix, not even last-known" — the
/// backend accepts and stores a GPS-less SOS rather than a (0,0) placeholder
/// that would misrepresent the patient's position (audit B3).
typedef GpsFix = ({double? lat, double? lng, double? acc});

/// Fresh-fix ceiling for a standalone acquisition.
const Duration _fixCeiling = Duration(seconds: 10);

/// A prefetched fix older than this is no longer a picture of where the
/// patient is now, so it is discarded instead of being sent as "current".
const Duration _prefetchMaxAge = Duration(minutes: 2);

/// How long the SOS send waits for an already-running acquisition before
/// falling back to the last known fix. This is the whole reason the prefetch
/// exists: NFR-02 allows 5 s from SOS confirmation to the Guardian receiving
/// it, so the send path must never spend its budget waiting for GPS.
const Duration defaultSosWaitBudget = Duration(seconds: 1);

/// A GPS fix, with an explicit ceiling, then last-known, then nothing.
Future<GpsFix> currentPosition({Duration timeLimit = _fixCeiling}) async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      await Geolocator.requestPermission();
    }
    final p = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: timeLimit,
    );
    return (lat: p.latitude, lng: p.longitude, acc: p.accuracy);
  } catch (_) {
    return lastKnownPosition();
  }
}

/// The newest cached fix from the OS, or all-null when there is none.
Future<GpsFix> lastKnownPosition() async {
  try {
    final last = await Geolocator.getLastKnownPosition();
    if (last != null) {
      return (lat: last.latitude, lng: last.longitude, acc: last.accuracy);
    }
  } catch (_) {
    // Fall through — no fix available at all.
  }
  return (lat: null, lng: null, acc: null);
}

/// Starts the GPS acquisition before the SOS is sent.
///
/// FallGuard gives the patient a 15 s countdown after a probable fall. Starting
/// the fix when that countdown starts turns those 15 s into the acquisition
/// window instead of spending the NFR-02 budget on it afterwards. The send path
/// only ever waits [defaultSosWaitBudget] for it, so a slow or missing fix can
/// delay the SOS by at most a second.
///
/// State is per-instance so tests can drive it without a device; the app uses
/// the [sosPositionPrefetch] singleton.
class PositionPrefetch {
  PositionPrefetch({
    Future<GpsFix> Function(Duration timeLimit)? fetch,
    Future<GpsFix> Function()? lastKnown,
    DateTime Function()? now,
  })  : _fetch = fetch ?? _freshFix,
        _lastKnown = lastKnown ?? lastKnownPosition,
        _now = now ?? DateTime.now;

  static Future<GpsFix> _freshFix(Duration timeLimit) =>
      currentPosition(timeLimit: timeLimit);

  final Future<GpsFix> Function(Duration timeLimit) _fetch;
  final Future<GpsFix> Function() _lastKnown;
  final DateTime Function() _now;

  Future<GpsFix>? _inFlight;
  DateTime? _startedAt;

  /// True while an acquisition is running.
  bool get inFlight => _inFlight != null;

  /// Fire-and-forget. Called when the fall countdown starts; repeated calls
  /// while one acquisition is running are ignored.
  void start() {
    if (_inFlight != null) return;
    _startedAt = _now();
    // Swallow errors here: an acquisition nobody is waiting on yet must not
    // surface as an unhandled async error.
    _inFlight = _fetch(_fixCeiling).then<GpsFix>(
      (fix) => fix,
      onError: (_) => (lat: null, lng: null, acc: null),
    );
  }

  /// Fix to send with the SOS. Consumes the prefetch, waits at most [budget]
  /// for it, and otherwise returns the last known fix immediately.
  Future<GpsFix> resolveForSend({
    Duration budget = defaultSosWaitBudget,
  }) async {
    final pending = _inFlight;
    final startedAt = _startedAt;
    _inFlight = null;
    _startedAt = null;

    if (pending != null &&
        startedAt != null &&
        _now().difference(startedAt) <= _prefetchMaxAge) {
      try {
        final fix = await pending.timeout(budget);
        // An all-null result means the acquisition found nothing (or failed);
        // the caller still deserves the last known fix instead of "unknown".
        if (fix.lat != null || fix.lng != null) return fix;
      } on TimeoutException {
        // Still acquiring. Do not make the patient wait for a map pin.
      }
    }
    return _lastKnown();
  }
}

/// App-wide instance. `sendFallSos` consumes it; the FallGuard countdown starts
/// it (see main.dart).
final PositionPrefetch sosPositionPrefetch = PositionPrefetch();

/// Sends the fall-sourced SOS. `source: fall_detected` is what makes the
/// backend write the `fall_events` row, so it must never be defaulted away.
Future<bool> sendFallSos(EmergencyProvider emergency) async {
  final pos = await sosPositionPrefetch.resolveForSend();
  return emergency.triggerSOS(
    pos.lat,
    pos.lng,
    accuracy: pos.acc,
    source: 'fall_detected',
  );
}
