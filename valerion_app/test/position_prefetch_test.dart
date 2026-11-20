import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/service/fall_sos_service.dart';

const GpsFix _fresh = (lat: -6.9731, lng: 107.6302, acc: 4.0);
const GpsFix _stale = (lat: 1.0, lng: 2.0, acc: 99.0);

void main() {
  test('prefetched fix is used without a second acquisition', () async {
    var fetches = 0;
    final prefetch = PositionPrefetch(
      fetch: (_) async {
        fetches++;
        return _fresh;
      },
      lastKnown: () async => _stale,
    );

    prefetch.start();
    expect(await prefetch.resolveForSend(), _fresh);
    expect(fetches, 1);
  });

  test('no prefetch -> last known fix, no blocking acquisition', () async {
    var fetches = 0;
    final prefetch = PositionPrefetch(
      fetch: (_) async {
        fetches++;
        return _fresh;
      },
      lastKnown: () async => _stale,
    );

    expect(await prefetch.resolveForSend(), _stale);
    expect(fetches, 0);
  });

  test('a slow acquisition delays the SOS by at most the wait budget', () async {
    final never = Completer<GpsFix>();
    final prefetch = PositionPrefetch(
      fetch: (_) => never.future,
      lastKnown: () async => _stale,
    );

    prefetch.start();
    final watch = Stopwatch()..start();
    final fix = await prefetch.resolveForSend(
      budget: const Duration(milliseconds: 30),
    );
    watch.stop();

    expect(fix, _stale);
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });

  test('a prefetch older than the freshness limit is discarded', () async {
    var clock = DateTime(2026, 1, 1, 8);
    final prefetch = PositionPrefetch(
      fetch: (_) async => _fresh,
      lastKnown: () async => _stale,
      now: () => clock,
    );

    prefetch.start();
    clock = clock.add(const Duration(minutes: 3));
    expect(await prefetch.resolveForSend(), _stale);
  });

  test('start() is ignored while an acquisition is already running', () async {
    var fetches = 0;
    final completer = Completer<GpsFix>();
    final prefetch = PositionPrefetch(
      fetch: (_) {
        fetches++;
        return completer.future;
      },
      lastKnown: () async => _stale,
    );

    prefetch.start();
    prefetch.start();
    expect(fetches, 1);
    expect(prefetch.inFlight, true);

    completer.complete(_fresh);
    expect(await prefetch.resolveForSend(), _fresh);
  });

  test('a failing acquisition degrades to the last known fix', () async {
    final prefetch = PositionPrefetch(
      fetch: (_) => Future<GpsFix>.error(StateError('no provider')),
      lastKnown: () async => _stale,
    );

    prefetch.start();
    expect(await prefetch.resolveForSend(), _stale);
  });
}
