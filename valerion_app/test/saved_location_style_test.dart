import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/config/saved_location_style.dart';
import 'package:valerion_app/config/theme.dart';

void main() {
  group('savedLocationColor & savedLocationIcon', () {
    test('uses distinct category colours and icons from the FR-24 spec', () {
      expect(savedLocationColor('home'), ValerionTheme.sageGreen);
      expect(savedLocationColor('office'), const Color(0xFF2563EB));
      expect(savedLocationColor('hospital'), ValerionTheme.coralRed);
      expect(savedLocationColor('custom'), ValerionTheme.warningYellow);

      expect(savedLocationIcon('home'), Icons.home_rounded);
      expect(savedLocationIcon('office'), Icons.business_rounded);
      expect(savedLocationIcon('hospital'), Icons.local_hospital_rounded);
      expect(savedLocationIcon('custom'), Icons.place_rounded);
    });

    test('unknown category degrades to custom yellow/place instead of throwing', () {
      expect(savedLocationColor('pharmacy'), ValerionTheme.warningYellow);
      expect(savedLocationColor(''), ValerionTheme.warningYellow);
      expect(savedLocationIcon('pharmacy'), Icons.place_rounded);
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
