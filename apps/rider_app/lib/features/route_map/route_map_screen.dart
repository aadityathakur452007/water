import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart' show ExternalMapLink;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../tracking/tracking_service.dart';
import 'route_plan.dart';

const _kTilesLight =
    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';
const _kTilesDark =
    'https://basemaps.cartocdn.com/rastertiles/dark_all/{z}/{x}/{y}.png';
const _kTilesOsmFallback =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// In-app route map (ADR-358): numbered stops in order, road line from the
/// server route plan, next-stop card one tap from the existing delivery
/// sheet. External Google Maps survives only as a quiet overflow action.
class RouteMapScreen extends StatefulWidget {
  const RouteMapScreen({
    super.key,
    required this.api,
    required this.stops,
    required this.tracking,
    required this.focusStopId,
    required this.onMarkDelivered,
    required this.onCall,
  });

  final ApiClient api;
  final List<Map<String, dynamic>> stops;
  final RiderTrackingController? tracking;
  final String? focusStopId;

  /// Resolves to the PodSheet outcome: 'delivered' | 'failed' | 'cancelled'
  /// | 'dismissed'. Only delivered/failed/cancelled advance the route.
  final Future<String> Function(Map<String, dynamic> stop) onMarkDelivered;
  final void Function(String phone) onCall;

  @override
  State<RouteMapScreen> createState() => _RouteMapScreenState();
}

class _RouteMapScreenState extends State<RouteMapScreen> {
  final MapController _mapCtrl = MapController();
  final NetworkTileProvider _tileProvider = NetworkTileProvider(
    cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
      maxCacheSize: 200 * 1024 * 1024,
      overrideFreshAge: const Duration(days: 7),
    ),
  );
  late List<Map<String, dynamic>> _stops;
  String? _selectedStopId;
  RoutePlan? _plan;
  LatLng? _riderPos;
  double? _bearingRad;
  bool _planInFlight = false;
  bool _pinBusy = false;
  bool _fitted = false;
  bool _tileError = false;
  bool _useOsmFallback = false;
  int _tileResetSeed = 0;
  int _offRouteStrikes = 0;

  @override
  void initState() {
    super.initState();
    _stops = [...widget.stops]..sort((a, b) => _seqOf(a).compareTo(_seqOf(b)));
    _selectedStopId = widget.focusStopId ?? _nextPendingId();
    _riderPos = _trackingPos();
    widget.tracking?.addListener(_onTrackingChanged);
    unawaited(_loadLastKnown());
    unawaited(_fetchPlan());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fitStopsIfUnfitted();
    });
  }

  @override
  void dispose() {
    widget.tracking?.removeListener(_onTrackingChanged);
    _tileProvider.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  int _seqOf(Map<String, dynamic> s) => (s['seq'] as num?)?.toInt() ?? 9999;
  String _idOf(Map<String, dynamic> s) => s['id']?.toString() ?? '';
  bool _isPending(Map<String, dynamic> s) => s['status'] == 'pending';
  String? _nextPendingId() {
    for (final s in _stops) {
      if (_isPending(s)) return _idOf(s);
    }
    return null;
  }

  LatLng? _trackingPos() {
    final snap = widget.tracking?.snapshot;
    final lat = snap?.lastLat;
    final lng = snap?.lastLng;
    if (lat != null && lng != null) return LatLng(lat, lng);
    return null;
  }

  Future<void> _loadLastKnown() async {
    if (_riderPos != null) return;
    try {
      final pos = await Geolocator.getLastKnownPosition();
      if (pos == null || !mounted) return;
      setState(() => _riderPos = LatLng(pos.latitude, pos.longitude));
      unawaited(_fetchPlan());
    } catch (_) {
      // No fix yet: the map still shows stops; distances stay hidden.
    }
  }

  void _onTrackingChanged() {
    final pos = _trackingPos();
    if (pos == null || pos == _riderPos) return;
    final prev = _riderPos;
    if (prev != null && haversineMeters(prev, pos) >= 5) {
      final dLng = (pos.longitude - prev.longitude) * math.pi / 180;
      final dLat = (pos.latitude - prev.latitude) * math.pi / 180;
      _bearingRad = math.atan2(
        dLng * math.cos(prev.latitude * math.pi / 180),
        dLat,
      );
    }
    _riderPos = pos;
    if (mounted) setState(() {});
    final plan = _plan;
    if (plan == null || plan.geometry.length < 2 || _planInFlight) return;
    if (nearestDistanceToLineM(pos, plan.geometry) > 60) {
      _offRouteStrikes++;
      if (_offRouteStrikes >= 2) {
        _offRouteStrikes = 0;
        unawaited(_fetchPlan());
      }
    } else {
      _offRouteStrikes = 0;
    }
  }

  Future<void> _fetchPlan() async {
    final origin = _riderPos ?? _trackingPos();
    if (origin == null || _planInFlight) return;
    final pendingIds = [
      for (final s in _stops)
        if (_isPending(s)) _idOf(s),
    ];
    if (pendingIds.isEmpty) return;
    _planInFlight = true;
    try {
      final res = await widget.api.getRoutePlan(
        originLat: origin.latitude,
        originLng: origin.longitude,
        stopIds: pendingIds,
        lockedStopId: _nextPendingId(),
      );
      if (!mounted) return;
      final plan = RoutePlan.fromJson(res);
      setState(() {
        _plan = plan;
        // Silent auto-optimize: display pending stops in the server order.
        final byId = {for (final s in _stops) _idOf(s): s};
        final reordered = <Map<String, dynamic>>[
          for (final id in plan.orderedStopIds)
            if (byId[id] != null && _isPending(byId[id]!)) byId[id]!,
          for (final s in _stops)
            if (_isPending(s) && !plan.orderedStopIds.contains(_idOf(s))) s,
        ];
        final done = [
          for (final s in _stops)
            if (!_isPending(s)) s,
        ];
        _stops = [...done, ...reordered];
        _selectedStopId ??= plan.orderedStopIds.firstOrNull;
      });
      _fitToRoute(plan);
    } catch (_) {
      // Routing shed/offline: pins + sequenced list still work (doc 05).
      if (mounted) setState(() {});
    } finally {
      _planInFlight = false;
    }
  }

  void _fitStopsIfUnfitted() {
    if (_fitted) return;
    final pts = <LatLng>[
      ?_riderPos,
      for (final s in _stops) ?stopLatLng(s),
    ];
    if (pts.isEmpty) return;
    _fitted = true;
    try {
      if (pts.length == 1) {
        _mapCtrl.move(pts.first, 15);
      } else {
        _mapCtrl.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(pts),
            padding: const EdgeInsets.fromLTRB(40, 40, 40, 40),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _capturePinForStop(Map<String, dynamic> stop) async {
    final stopId = _idOf(stop);
    if (_pinBusy || stopId.isEmpty) return;
    setState(() => _pinBusy = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          showAppToast(
            context,
            'Allow location permission to save doorstep pin.',
            tone: AppToastTone.info,
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      await widget.api.updateStopPin(
        stopId: stopId,
        lat: pos.latitude,
        lng: pos.longitude,
      );
      if (!mounted) return;
      setState(() {
        _stops = [
          for (final s in _stops)
            if (_idOf(s) == stopId)
              {...s, 'lat': pos.latitude, 'lng': pos.longitude}
            else
              s,
        ];
      });
      showAppToast(context, 'Doorstep pin saved', tone: AppToastTone.success);
      _fitted = false;
      unawaited(_fetchPlan());
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          friendlyErrorText(e, fallback: 'Could not save pin'),
          tone: AppToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _pinBusy = false);
    }
  }

  void _fitToRoute(RoutePlan plan) {
    if (_fitted || plan.geometry.isEmpty) return;
    _fitted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _mapCtrl.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(plan.geometry),
            padding: const EdgeInsets.fromLTRB(40, 40, 40, 40),
          ),
        );
      } catch (_) {}
    });
  }

  void _centerOn(LatLng point, {double zoom = 15}) {
    try {
      _mapCtrl.move(point, zoom);
    } catch (_) {}
  }

  Future<void> _openExternal(Map<String, dynamic> stop) async {
    final pt = stopLatLng(stop);
    final addr = (stop['address'] as Map<String, dynamic>?) ?? const {};
    final uri = ExternalMapLink.googleMapsNavigateUri(
      lat: pt?.latitude,
      lng: pt?.longitude,
      address: addr['formatted']?.toString() ?? '',
      pincode: addr['pincode']?.toString() ?? '',
    );
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _deliver(Map<String, dynamic> stop) async {
    final outcome = await widget.onMarkDelivered(stop);
    if (!mounted || outcome == 'dismissed') return;
    final newStatus = switch (outcome) {
      'delivered' => 'done',
      'failed' => 'failed',
      'cancelled' => 'cancelled',
      _ => 'done',
    };
    setState(() {
      _stops = [
        for (final s in _stops)
          if (_idOf(s) == _idOf(stop)) {...s, 'status': newStatus} else s,
      ];
      if (_selectedStopId == _idOf(stop)) _selectedStopId = _nextPendingId();
    });
    _fitted = false;
    unawaited(_fetchPlan());
  }

  Map<String, dynamic>? get _selected {
    for (final s in _stops) {
      if (_idOf(s) == _selectedStopId) return s;
    }
    return _stops.where(_isPending).firstOrNull ??
        (_stops.isEmpty ? null : _stops.first);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final bright = Theme.of(context).brightness;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Morning route'),
        actions: [
          if (selected != null)
            IconButton(
              tooltip: 'Open in Google Maps',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => unawaited(_openExternal(selected)),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildMap(bright)),
          _buildStopChips(),
          if (selected != null) _buildNextCard(selected),
        ],
      ),
    );
  }

  Widget _buildMap(Brightness bright) {
    final isDark = bright == Brightness.dark;
    final markers = <Marker>[];
    final pendingOrdered = [
      for (final s in _stops)
        if (_isPending(s)) s,
    ];
    for (final stop in _stops) {
      final pt = stopLatLng(stop);
      if (pt == null) continue;
      final isDone = !_isPending(stop);
      final idx = pendingOrdered.indexWhere((s) => _idOf(s) == _idOf(stop));
      final isNext = idx == 0 && !isDone;
      final size = isNext ? 40.0 : 32.0;
      markers.add(
        Marker(
          point: pt,
          width: size,
          height: size,
          alignment: Alignment.center,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() => _selectedStopId = _idOf(stop));
              _centerOn(pt, zoom: 15);
            },
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDone
                    ? ShodashaTheme.mutedOf(context)
                    : (isNext
                          ? ShodashaTheme.blueAccentOf(context)
                          : ShodashaTheme.blue),
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: isDone
                  ? const Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: Colors.white,
                    )
                  : Text(
                      '${idx + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    final riderPos = _riderPos;
    final accuracy = widget.tracking?.snapshot.lastAccuracyM;
    final trailPoints = <LatLng>[
      for (final p in widget.tracking?.snapshot.trail ?? const <List<double>>[])
        if (p.length >= 2) LatLng(p[0], p[1]),
      ?riderPos,
    ];
    return Stack(
      children: [
        FlutterMap(
          mapController: _mapCtrl,
          options: MapOptions(
            initialCenter:
                riderPos ??
                stopLatLng(_selected ?? _stops.firstOrNull ?? {}) ??
                const LatLng(20.5937, 78.9629),
            initialZoom: (riderPos != null || stopLatLng(_selected ?? {}) != null)
                ? 14
                : 5,
            onTap: (_, _) {
              if (_tileError) {
                setState(() {
                  _tileError = false;
                  _tileResetSeed++;
                });
              }
            },
          ),
          children: [
            TileLayer(
              key: ValueKey('rider-tiles-$bright-$_useOsmFallback-$_tileResetSeed'),
              urlTemplate: _useOsmFallback
                  ? _kTilesOsmFallback
                  : (isDark ? _kTilesDark : _kTilesLight),
              userAgentPackageName: 'com.shodasha.rider_app',
              tileProvider: _tileProvider,
              errorTileCallback: (_, _, _) {
                if (!_useOsmFallback && mounted) {
                  setState(() => _useOsmFallback = true);
                } else if (!_tileError && mounted) {
                  setState(() => _tileError = true);
                }
              },
            ),
            if (trailPoints.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: trailPoints,
                    strokeWidth: 4.5,
                    color: const Color(0xFFF97316),
                  ),
                ],
              ),
            if (_plan != null && _plan!.geometry.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: _plan!.geometry,
                    strokeWidth: 5,
                    color: ShodashaTheme.blueAccentOf(context),
                    borderColor: isDark
                        ? const Color(0xFF0B1220)
                        : Colors.white,
                    borderStrokeWidth: 7,
                  ),
                ],
              ),
            if (riderPos != null &&
                accuracy != null &&
                accuracy > 0 &&
                accuracy <= 250)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: riderPos,
                    radius: accuracy.clamp(8, 120),
                    useRadiusInMeter: true,
                    color: ShodashaTheme.blueAccentOf(context)
                        .withValues(alpha: 0.12),
                    borderColor: ShodashaTheme.blueAccentOf(context)
                        .withValues(alpha: 0.35),
                    borderStrokeWidth: 1.5,
                  ),
                ],
              ),
            MarkerLayer(markers: markers),
            if (riderPos != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: riderPos,
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ShodashaTheme.blueAccentOf(context),
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: _bearingRad == null
                          ? null
                          : Transform.rotate(
                              angle: _bearingRad!,
                              child: const Icon(
                                Icons.navigation_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
          ],
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: ShodashaTheme.surfaceOf(context).withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '© OpenStreetMap contributors · © CARTO',
              style: ShodashaType.micro.copyWith(
                color: ShodashaTheme.mutedOf(context),
                fontSize: 10,
              ),
            ),
          ),
        ),
        if (_tileError)
          Positioned(
            left: 16,
            top: 12,
            child: Material(
              color: ShodashaTheme.surfaceOf(context),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  _tileError = false;
                  _tileResetSeed++;
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off_outlined,
                        size: 18,
                        color: ShodashaTheme.warningInkOf(context),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Map tiles could not load · Retry',
                        style: ShodashaType.bodyOf(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (riderPos != null)
          Positioned(
            right: 16,
            top: 12,
            child: FloatingActionButton.small(
              heroTag: 'rider-recenter',
              tooltip: 'Centre on me',
              onPressed: () => _centerOn(riderPos, zoom: 15),
              child: const Icon(Icons.my_location_rounded),
            ),
          ),
      ],
    );
  }

  Widget _buildStopChips() {
    final pending = [
      for (final s in _stops)
        if (_isPending(s)) s,
    ];
    if (pending.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppGrid.page,
          vertical: 8,
        ),
        itemCount: pending.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final stop = pending[i];
          final leg = _plan?.legsByStop[_idOf(stop)];
          final selected = _idOf(stop) == _selectedStopId;
          final name = stop['customer_name']?.toString() ?? 'Customer';
          return Material(
            color: selected
                ? ShodashaTheme.blueTintOf(context)
                : ShodashaTheme.surfaceOf(context),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                setState(() => _selectedStopId = _idOf(stop));
                final pt = stopLatLng(stop);
                if (pt != null) _centerOn(pt, zoom: 15);
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected
                        ? ShodashaTheme.blueAccentOf(context)
                        : ShodashaTheme.borderOf(context),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${i + 1}',
                      style: ShodashaType.bodyBoldOf(context)
                          .copyWith(color: ShodashaTheme.blueAccentOf(context)),
                    ),
                    const SizedBox(width: 6),
                    Text(name, style: ShodashaType.bodyOf(context)),
                    if (leg != null && !leg.pinMissing) ...[
                      const SizedBox(width: 6),
                      Text(
                        formatRouteDistance(leg.distanceM),
                        style: ShodashaType.micro.copyWith(
                          color: ShodashaTheme.mutedOf(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNextCard(Map<String, dynamic> stop) {
    final pending = [
      for (final s in _stops)
        if (_isPending(s)) s,
    ];
    final idx = pending.indexWhere((s) => _idOf(s) == _idOf(stop));
    final leg = _plan?.legsByStop[_idOf(stop)];
    final addr = (stop['address'] as Map<String, dynamic>?) ?? const {};
    final formatted = addr['formatted']?.toString() ?? 'Delivery address';
    final landmark = addr['landmark']?.toString() ?? '';
    final qty = stop['quantity']?.toString() ?? '1';
    final due = (stop['amount_due'] as num?)?.toInt() ?? 0;
    final phone = stop['customer_phone']?.toString() ?? '';
    final isPending = _isPending(stop);
    String? distanceLine;
    if (leg != null && !leg.pinMissing && isPending) {
      final straight = _plan?.isStraightLine == true;
      distanceLine =
          '${formatRouteDistance(leg.distanceM)} · ${formatRouteDuration(leg.durationS)}${straight ? ' · straight-line' : ''}';
    } else if (leg != null && leg.pinMissing) {
      distanceLine = 'Pin not set for this stop';
    } else if (_riderPos != null && stopLatLng(stop) != null && isPending) {
      distanceLine =
          '${formatRouteDistance(haversineMeters(_riderPos!, stopLatLng(stop)!))} · straight-line';
      if (_plan == null) {
        distanceLine =
            '$distanceLine · route could not be loaded, showing stops in order';
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border(top: BorderSide(color: ShodashaTheme.borderOf(context))),
      ),
      padding: const EdgeInsets.fromLTRB(AppGrid.page, 12, AppGrid.page, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isPending
                      ? 'Stop ${idx + 1} of ${pending.length}'
                      : 'Delivered',
                  style: ShodashaType.micro.copyWith(
                    color: ShodashaTheme.blueAccentOf(context),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (distanceLine != null)
                Text(
                  distanceLine,
                  style: ShodashaType.bodyBoldOf(context).copyWith(
                    color: ShodashaTheme.inkOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            stop['customer_name']?.toString() ?? 'Customer',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ShodashaType.titleOf(context),
          ),
          Text(
            landmark.isNotEmpty ? '$formatted · $landmark' : formatted,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ShodashaType.micro.copyWith(
              color: ShodashaTheme.mutedOf(context),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            due > 0
                ? '$qty x 20L Jar · Collect ₹${due ~/ 100}'
                : '$qty x 20L Jar',
            style: ShodashaType.micro.copyWith(
              color: ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 176,
                child: AppGradientButton(
                  label: isPending ? 'Mark delivered' : 'Delivered',
                  icon: Icons.check_rounded,
                  enabled: isPending,
                  onTap: isPending ? null : () {},
                  onTapAsync: isPending ? () => _deliver(stop) : null,
                ),
              ),
              JellyMapPill(
                icon: Icons.directions_rounded,
                label: 'Google Maps',
                foregroundColor: ShodashaTheme.emeraldDark,
                onTap: () => unawaited(_openExternal(stop)),
              ),
              if (stopLatLng(stop) == null && isPending)
                JellyMapPill(
                  icon: Icons.add_location_alt_rounded,
                  label: _pinBusy ? 'Pinning…' : 'Pin Here',
                  busy: _pinBusy,
                  onTap: _pinBusy ? null : () => _capturePinForStop(stop),
                ),
              if (phone.isNotEmpty)
                JellyMapPill(
                  icon: Icons.call_rounded,
                  label: 'Call',
                  foregroundColor: ShodashaTheme.inkOf(context),
                  onTap: () => widget.onCall(phone),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
