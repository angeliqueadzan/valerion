import 'package:battery_plus/battery_plus.dart';

// Provides real-time device battery level for inclusion in SOS payloads
// and Guardian dashboard display.
class BatteryService {
  final Battery _battery = Battery();

  Future<int> getBatteryLevel() async {
    return await _battery.batteryLevel;
  }

  Stream<int> get batteryStream => Stream.periodic(
        const Duration(minutes: 5),
        (_) async => await _battery.batteryLevel,
      ).asyncMap((f) => f);
}
