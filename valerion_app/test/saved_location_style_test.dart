import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:valerion_app/config/saved_location_style.dart';

void main() {
  group('savedLocationHue', () {
    test('uses the built-in category hues from the S-12 spec', () {
      expect(savedLocationHue('home'), BitmapDescriptor.hueGreen);
      expect(savedLocationHue('office'), BitmapDescriptor.hueBlue);
      expect(savedLocationHue('hospital'), BitmapDescriptor.hueRed);
      expect(savedLocationHue('custom'), BitmapDescriptor.hueYellow);
    });

    test('unknown category degrades to yellow instead of throwing', () {
      expect(savedLocationHue('pharmacy'), BitmapDescriptor.hueYellow);
      expect(savedLocationHue(''), BitmapDescriptor.hueYellow);
    });
  });

  group('savedLocationLabel', () {
    test('matches the wording used in the location list', () {
      expect(savedLocationLabel('home'), 'Rumah');
      expect(savedLocationLabel('office'), 'Kantor');
      expect(savedLocationLabel('hospital'), 'Rumah Sakit');
      expect(savedLocationLabel('custom'), 'Lainnya');
    });

    test('unknown category degrades to Lainnya', () {
      expect(savedLocationLabel('pharmacy'), 'Lainnya');
    });
  });
}
