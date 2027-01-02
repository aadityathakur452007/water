/// Builds 2nd-measure Google Maps fallback links cleanly across Customer,
/// Rider, and Vendor apps whenever OSM pins or road geometry are unavailable.
class ExternalMapLink {
  const ExternalMapLink._();

  static Uri? googleMapsNavigateUri({
    double? lat,
    double? lng,
    String address = '',
    String pincode = '',
  }) {
    final validCoords =
        lat != null &&
        lng != null &&
        !(lat == 0.0 && lng == 0.0) &&
        lat.abs() <= 90 &&
        lng.abs() <= 180;
    if (validCoords) {
      return Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving',
      );
    }
    final qParts = <String>[
      if (address.trim().isNotEmpty) address.trim(),
      if (pincode.trim().isNotEmpty) pincode.trim(),
    ];
    if (qParts.isEmpty) return null;
    return Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(qParts.join(', '))}',
    );
  }
}
