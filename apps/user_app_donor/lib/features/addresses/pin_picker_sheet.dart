// Map pin picker (WS-H3c + 069): tap-to-pin, OSM Nominatim place search,
// current GPS button, and OSM tile fallback.

import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show ExternalMapLink, OsmGeocoder, OsmPlace;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

Future<LatLng?> showPinPickerSheet(
  BuildContext context, {
  LatLng? initial,
  String? initialSearchQuery,
}) async {
  return showAppSheet<LatLng>(
    context: context,
    builder: (_) => _PinPickerSheet(
      initial: initial,
      initialSearchQuery: initialSearchQuery,
    ),
  );
}

class _PinPickerSheet extends StatefulWidget {
  const _PinPickerSheet({this.initial, this.initialSearchQuery});

  final LatLng? initial;
  final String? initialSearchQuery;

  @override
  State<_PinPickerSheet> createState() => _PinPickerSheetState();
}

class _PinPickerSheetState extends State<_PinPickerSheet> {
  static const _kCartoUrl =
      'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';
  static const _kOsmFallbackUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  final MapController _mapCtrl = MapController();
  late final TextEditingController _searchCtrl = TextEditingController(
    text: widget.initialSearchQuery ?? '',
  );
  LatLng? _picked;
  bool _locating = false;
  bool _searching = false;
  bool _searchedOnce = false;
  bool _useOsmFallback = false;
  String? _error;
  List<OsmPlace> _results = const [];

  @override
  void initState() {
    super.initState();
    _picked = widget.initial;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchPlace() async {
    final q = _searchCtrl.text.trim();
    if (q.length < 3) {
      setState(() => _error = 'Enter at least 3 characters to search.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _searching = true;
      _error = null;
    });
    final found = await OsmGeocoder.search(q, limit: 5);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _searchedOnce = true;
      _results = found;
      if (found.isEmpty) {
        _error = 'No matching place found on OSM. Tap map, Use GPS, or check Google Maps.';
      }
    });
  }

  Future<void> _openGoogleMapsFallback() async {
    final uri = ExternalMapLink.googleMapsNavigateUri(
      lat: _picked?.latitude,
      lng: _picked?.longitude,
      address: _searchCtrl.text.trim().isNotEmpty
          ? _searchCtrl.text.trim()
          : 'Bhopal',
    );
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() {
          _locating = false;
          _error = 'Location permission denied. Search or tap the map to pin.';
        });
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      final pt = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _picked = pt;
        _locating = false;
        _results = const [];
      });
      _mapCtrl.move(pt, 16);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locating = false;
        _error = 'Could not get current location. Search or tap the map.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final center = _picked ?? const LatLng(20.5937, 78.9629);
    final zoom = _picked != null ? 16.0 : 5.0;
    return AppSheet(
      title: 'Pin delivery location',
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => unawaited(_searchPlace()),
                  decoration: InputDecoration(
                    hintText: 'Search area, street or pincode',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: _searching ? '…' : 'Find',
                kind: AppButtonKind.secondary,
                expand: false,
                height: 44,
                onPressed: _searching ? null : _searchPlace,
              ),
            ],
          ),
          if (_results.isNotEmpty) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 132),
              child: Material(
                color: ShodashaTheme.surfaceElevatedOf(context),
                borderRadius: BorderRadius.circular(12),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: ShodashaTheme.borderOf(context),
                  ),
                  itemBuilder: (_, i) {
                    final place = _results[i];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.place_outlined,
                        size: 18,
                        color: ShodashaTheme.blueAccentOf(context),
                      ),
                      title: Text(
                        place.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onTap: () {
                        final pt = LatLng(place.lat, place.lng);
                        setState(() {
                          _picked = pt;
                          _results = const [];
                          _error = null;
                        });
                        _mapCtrl.move(pt, 16);
                      },
                    );
                  },
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 240,
              child: FlutterMap(
                mapController: _mapCtrl,
                options: MapOptions(
                  initialCenter: center,
                  initialZoom: zoom,
                  onTap: (_, pt) => setState(() => _picked = pt),
                ),
                children: [
                  TileLayer(
                    key: ValueKey('pin-tiles-$_useOsmFallback'),
                    urlTemplate:
                        _useOsmFallback ? _kOsmFallbackUrl : _kCartoUrl,
                    userAgentPackageName: 'com.shodasha.shodasha_donor',
                    errorTileCallback: (_, _, _) {
                      if (!_useOsmFallback && mounted) {
                        setState(() => _useOsmFallback = true);
                      }
                    },
                    tileProvider: NetworkTileProvider(
                      cachingProvider:
                          BuiltInMapCachingProvider.getOrCreateInstance(
                        maxCacheSize: 200 * 1024 * 1024,
                        overrideFreshAge: const Duration(days: 7),
                      ),
                    ),
                  ),
                  if (_picked != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _picked!,
                          width: 40,
                          height: 40,
                          child: const Icon(
                            Icons.location_pin,
                            size: 40,
                            color: ShodashaTheme.danger,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _picked != null
                ? 'Pin: ${_picked!.latitude.toStringAsFixed(5)}, ${_picked!.longitude.toStringAsFixed(5)}'
                : 'Search above, tap the map, or use current GPS location',
            style: TextStyle(
              fontSize: 12.5,
              color: ShodashaTheme.mutedOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.dangerInkOf(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              JellyMapPill(
                icon: Icons.my_location_rounded,
                label: _locating ? 'Locating…' : 'Use Current GPS',
                busy: _locating,
                onTap: _locating ? null : _useCurrentLocation,
              ),
              if (_searchedOnce && _results.isEmpty)
                JellyMapPill(
                  icon: Icons.map_outlined,
                  label: 'Google Maps',
                  foregroundColor: ShodashaTheme.emeraldDark,
                  onTap: () => unawaited(_openGoogleMapsFallback()),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppGradientButton(
            label: 'Confirm location',
            icon: Icons.check_rounded,
            enabled: _picked != null,
            onTap: _picked == null
                ? null
                : () => Navigator.of(context).pop(_picked),
          ),
        ],
      ),
    );
  }
}
