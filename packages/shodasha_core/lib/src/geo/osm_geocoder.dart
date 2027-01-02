import 'dart:convert';

import 'package:http/http.dart' as http;

class OsmPlace {
  const OsmPlace({
    required this.displayName,
    required this.lat,
    required this.lng,
  });

  final String displayName;
  final double lat;
  final double lng;
}

/// Lightweight OpenStreetMap Nominatim search & geocode helper (no API key).
class OsmGeocoder {
  const OsmGeocoder._();

  static const _headers = {
    'User-Agent': 'ShodashaWaterApp/1.0 (https://shodasha.kz.ci)',
    'Accept': 'application/json',
  };

  static Future<List<OsmPlace>> search(
    String query, {
    int limit = 5,
    http.Client? client,
  }) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': q,
      'format': 'json',
      'countrycodes': 'in',
      'limit': '$limit',
      'addressdetails': '0',
    });
    final c = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final resp = await c
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      if (decoded is! List) return const [];
      final out = <OsmPlace>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final lat = double.tryParse(raw['lat']?.toString() ?? '');
        final lng = double.tryParse(raw['lon']?.toString() ?? '');
        final name = raw['display_name']?.toString().trim() ?? '';
        if (lat != null &&
            lng != null &&
            name.isNotEmpty &&
            !(lat == 0 && lng == 0)) {
          out.add(OsmPlace(displayName: name, lat: lat, lng: lng));
        }
      }
      return out;
    } catch (_) {
      return const [];
    } finally {
      if (ownsClient) c.close();
    }
  }

  /// Best-effort single coordinate lookup for a street + pincode fallback.
  static Future<OsmPlace?> geocodeBestEffort({
    required String address,
    required String pincode,
    http.Client? client,
  }) async {
    final cleanAddr = address.trim();
    final cleanPin = pincode.trim();
    if (cleanAddr.isNotEmpty && cleanPin.isNotEmpty) {
      final exact = await search('$cleanAddr, $cleanPin, India', limit: 1, client: client);
      if (exact.isNotEmpty) return exact.first;
    }
    if (cleanPin.isNotEmpty) {
      final pinOnly = await search('$cleanPin, India', limit: 1, client: client);
      if (pinOnly.isNotEmpty) return pinOnly.first;
    }
    return null;
  }
}
