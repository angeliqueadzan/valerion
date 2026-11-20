import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/service/fcm_service.dart';

/// S-6: a foreground Red Alert must reach in-app listeners (the Guardian
/// dashboard's first-aid panel) in addition to the local notification
/// render, which showForMessage guards internally so this dispatch is safe
/// to exercise without Firebase init.
RemoteMessage _msg(Map<String, String> data) => RemoteMessage(
      messageId: 'm-1',
      data: data,
    );

void main() {
  setUp(() => FcmService.onAlertData = null);
  tearDown(() => FcmService.onAlertData = null);

  test('registered listener receives the message data on dispatch', () {
    final seen = <Map<String, String>>[];
    FcmService.onAlertData = (data) => seen.add(data);

    FcmService.dispatchForegroundAlert(_msg({
      'type': 'sos',
      'event_id': 'evt-1',
      'hw_id': 'hw-1',
    }));

    expect(seen, hasLength(1));
    expect(seen.single['type'], 'sos');
    expect(seen.single['hw_id'], 'hw-1');
  });

  test('no listener registered: dispatch does not throw', () {
    expect(
      () => FcmService.dispatchForegroundAlert(_msg({'type': 'sos'})),
      returnsNormally,
    );
  });

  test('listener can be replaced (dashboard rebuild re-registers)', () {
    final first = <String>[];
    final second = <String>[];
    FcmService.onAlertData = (data) => first.add(data['type'] ?? '');
    FcmService.onAlertData = (data) => second.add(data['type'] ?? '');

    FcmService.dispatchForegroundAlert(_msg({'type': 'sos'}));

    expect(first, isEmpty, reason: 'the replaced listener must not fire');
    expect(second, ['sos']);
  });
}
