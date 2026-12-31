// Map pin picker (WS-H3c): tap-to-pin with OSM tiles + current GPS button.
// Zero hardcoded Bhopal default sent as real address coords.

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

Future<LatLng?> showPinPickerSheet(
  BuildContext context, {
  LatLng? initial,
}) async {
  return showAppSheet<LatLng>(
    context: context,
    builder: (_) => _PinPickerSheet(initial: initial),
  );
}

class _PinPickerSheet extends StatefulWidget {
  const _PinPickerSheet({this.initial});

  final LatLng? initial;

  @override
  State<_PinPickerSheet> createState() => _PinPickerSheetState();
}

class _PinPickerSheetState extends State<_PinPickerSheet> {
  final MapController _mapCtrl = MapController();
  LatLng? _picked;
  bool _locating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _picked = widget.initial;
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
          _error = 'Location permission denied. Tap on the map to drop a pin.';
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
      });
      _mapCtrl.move(pt, 16);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locating = false;
        _error = 'Could not get current location. Tap the map instead.';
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
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 260,
              child: FlutterMap(
                mapController: _mapCtrl,
                options: MapOptions(
                  initialCenter: center,
                  initialZoom: zoom,
                  onTap: (_, pt) => setState(() => _picked = pt),
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.shodasha.shodasha_donor',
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
                : 'Tap the map or use current GPS location',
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
          AppButton(
            label: 'Use my location',
            kind: AppButtonKind.secondary,
            busy: _locating,
            busyLabel: 'Locating…',
            onPressed: _locating ? null : _useCurrentLocation,
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: 'Confirm pin',
            kind: AppButtonKind.primary,
            onPressed: _picked == null
                ? null
                : () => Navigator.of(context).pop(_picked),
          ),
        ],
      ),
    );
  }
}
