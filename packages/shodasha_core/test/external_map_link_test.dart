import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_core/shodasha_core.dart';

void main() {
  group('ExternalMapLink', () {
    test('builds driving directions URI when coordinates are valid', () {
      final uri = ExternalMapLink.googleMapsNavigateUri(
        lat: 23.2599,
        lng: 77.4126,
        address: 'Arera Colony',
      );
      expect(uri, isNotNull);
      expect(uri!.host, 'www.google.com');
      expect(uri.path, '/maps/dir/');
      expect(uri.queryParameters['destination'], '23.2599,77.4126');
      expect(uri.queryParameters['travelmode'], 'driving');
    });

    test('falls back to Google Maps address search when coords are 0,0 or null', () {
      final uri = ExternalMapLink.googleMapsNavigateUri(
        lat: 0.0,
        lng: 0.0,
        address: '12 Lake View',
        pincode: '462001',
      );
      expect(uri, isNotNull);
      expect(uri!.path, '/maps/search/');
      expect(uri.queryParameters['query'], '12 Lake View, 462001');
      expect(ExternalMapLink.googleMapsNavigateUri(), isNull);
    });
  });
}
