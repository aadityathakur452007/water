import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart' show ExternalMapLink;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/vendor_locale.dart';
import '../route/route_controller.dart';
import 'rider_live_card.dart';
import 'tracking_controller.dart';
import 'tracking_models.dart';

class VendorFleetMapScreen extends StatefulWidget {
  const VendorFleetMapScreen({
    super.key,
    required this.controller,
    this.initialRiderId,
    this.routeStops = const [],
  });

  final VendorTrackingController controller;
  final String? initialRiderId;

  /// Today's route stops (own vendor only) used to draw the selected
  /// rider's remaining-stop sequence; empty when opened without route data.
  final List<RouteStop> routeStops;

  @override
  State<VendorFleetMapScreen> createState() => _VendorFleetMapScreenState();
}

class _VendorFleetMapScreenState extends State<VendorFleetMapScreen>
    with SingleTickerProviderStateMixin {
  final MapController _mapCtrl = MapController();
  final NetworkTileProvider _tileProvider = NetworkTileProvider(
    cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
      maxCacheSize: 200 * 1024 * 1024,
      overrideFreshAge: const Duration(days: 7),
    ),
  );

  late final AnimationController _animCtrl;
  final Map<String, ({LatLng from, LatLng to, double fromDeg, double toDeg})>
      _tweens = {};
  final Map<String, LatLng> _renderedPos = {};
  final Map<String, double> _renderedDeg = {};

  bool _showList = false;
  bool _tileError = false;
  bool _useOsmFallback = false;
  bool _followSelected = true;
  bool _initialFitDone = false;
  String? _selectedRiderId;
  int _tileResetSeed = 0;

  // Selected-rider route plan (ADR-358 shared geometry via vendor proxy).
  List<LatLng> _routeGeometry = const [];
  List<String> _routeOrderedStopIds = const [];
  Map<String, double> _routeDistanceByStop = const {};
  String? _routeForRiderId;
  bool _routeInFlight = false;

  @override
  void initState() {
    super.initState();
    _selectedRiderId = widget.initialRiderId;
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..addListener(_onAnimTick);
    _syncTweens(widget.controller.riders, snap: true);
    widget.controller.addListener(_onUpdate);
    widget.controller.refresh(silent: true);
  }

  void _onAnimTick() {
    if (mounted) setState(() {});
  }

  List<RouteStop> _pendingStopsFor(VendorLiveRider rider) {
    final mine = widget.routeStops
        .where((s) => !s.isDone && !s.isCancelled && !s.isFailed)
        .where((s) => s.riderId == rider.riderId || (s.riderId.isEmpty && s.riderName == rider.riderName))
        .toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return mine;
  }

  void _maybeFetchRoutePlan() {
    final rider = widget.controller.riderById(_selectedRiderId);
    if (rider == null || !rider.hasCoordinates || _routeInFlight) return;
    final stops = _pendingStopsFor(rider);
    if (stops.isEmpty) return;
    // Refetch whenever the pending set changes (stop completed/assigned),
    // not only when the selected rider changes.
    final routeKey = '${rider.riderId}|${stops.map((s) => s.id).join(',')}';
    if (_routeForRiderId == routeKey) return;
    _routeInFlight = true;
    final forRider = rider.riderId;
    unawaited(() async {
      try {
        final res = await widget.controller.fetchRoutePlan(
          riderId: forRider,
          originLat: rider.lat!,
          originLng: rider.lng!,
          stopIds: [for (final s in stops) s.id],
          lockedStopId: stops.first.id,
        );
        if (!mounted || _selectedRiderId != forRider) return;
        final geometry = <LatLng>[];
        for (final raw in (res['geometry'] as List?) ?? const []) {
          if (raw is List && raw.length >= 2 && raw[0] is num && raw[1] is num) {
            geometry.add(LatLng((raw[0] as num).toDouble(), (raw[1] as num).toDouble()));
          }
        }
        final legs = <String, double>{};
        for (final raw in (res['legs'] as List?) ?? const []) {
          if (raw is Map && raw['stop_id'] is String && raw['distance_m'] is num) {
            legs[raw['stop_id'] as String] = (raw['distance_m'] as num).toDouble();
          }
        }
        setState(() {
          _routeGeometry = geometry;
          _routeDistanceByStop = legs;
          _routeOrderedStopIds = [
            for (final id in (res['ordered_stop_ids'] as List?) ?? const [])
              if (id is String) id,
          ];
          _routeForRiderId = routeKey;
        });
      } catch (_) {
        // Routing shed: rider pins alone still show fleet state.
      } finally {
        _routeInFlight = false;
      }
    }());
  }

  void _onUpdate() {
    if (!mounted) return;
    _syncTweens(widget.controller.riders, snap: false);
    _maybeFetchRoutePlan();
    if (!_initialFitDone && !_showList) {
      final located =
          widget.controller.riders.where((r) => r.hasCoordinates).toList();
      if (located.isNotEmpty) {
        _initialFitDone = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _recenter(widget.controller.riders);
        });
      }
    } else if (_followSelected && _selectedRiderId != null && !_showList) {
      final target = widget.controller.riderById(_selectedRiderId);
      if (target != null && target.hasCoordinates) {
        _mapCtrl.move(
          LatLng(target.lat!, target.lng!),
          math.max(_mapCtrl.camera.zoom, 14.5),
        );
      }
    }
    setState(() {});
  }

  void _syncTweens(List<VendorLiveRider> riders, {required bool snap}) {
    final t = Curves.easeOutCubic.transform(_animCtrl.value);
    var anyMoved = false;
    final activeIds = <String>{};

    for (final r in riders) {
      if (!r.hasCoordinates) continue;
      activeIds.add(r.riderId);
      final target = LatLng(r.lat!, r.lng!);
      final targetDeg = r.headingDeg ?? 0.0;
      final curPos = _lerpPos(r.riderId, t) ?? _renderedPos[r.riderId];
      final curDeg = _lerpDeg(r.riderId, t) ?? _renderedDeg[r.riderId] ?? targetDeg;

      if (snap || curPos == null) {
        _tweens[r.riderId] = (
          from: target,
          to: target,
          fromDeg: targetDeg,
          toDeg: targetDeg,
        );
        _renderedPos[r.riderId] = target;
        _renderedDeg[r.riderId] = targetDeg;
      } else {
        final prevTo = _tweens[r.riderId]?.to;
        final prevDegTo = _tweens[r.riderId]?.toDeg;
        if (prevTo != target || prevDegTo != targetDeg) {
          _tweens[r.riderId] = (
            from: curPos,
            to: target,
            fromDeg: curDeg,
            toDeg: targetDeg,
          );
          anyMoved = true;
        }
      }
    }

    _tweens.removeWhere((id, _) => !activeIds.contains(id));
    _renderedPos.removeWhere((id, _) => !activeIds.contains(id));
    _renderedDeg.removeWhere((id, _) => !activeIds.contains(id));

    if (anyMoved) {
      _animCtrl.forward(from: 0);
    }
  }

  LatLng? _lerpPos(String riderId, double t) {
    final pair = _tweens[riderId];
    if (pair == null) return null;
    final lat = pair.from.latitude + (pair.to.latitude - pair.from.latitude) * t;
    final lng =
        pair.from.longitude + (pair.to.longitude - pair.from.longitude) * t;
    final p = LatLng(lat, lng);
    _renderedPos[riderId] = p;
    return p;
  }

  double? _lerpDeg(String riderId, double t) {
    final pair = _tweens[riderId];
    if (pair == null) return null;
    final diff = ((pair.toDeg - pair.fromDeg + 540) % 360) - 180;
    final d = (pair.fromDeg + diff * t) % 360;
    _renderedDeg[riderId] = d;
    return d;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onUpdate);
    _animCtrl.dispose();
    _tileProvider.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  LatLng _initialCenter(List<VendorLiveRider> riders) {
    final target = widget.controller.riderById(_selectedRiderId);
    if (target != null && target.hasCoordinates) {
      return LatLng(target.lat!, target.lng!);
    }
    for (final r in riders) {
      if (r.hasCoordinates) return LatLng(r.lat!, r.lng!);
    }
    return const LatLng(23.2599, 77.4126);
  }

  void _recenter(List<VendorLiveRider> riders) {
    final located = riders.where((r) => r.hasCoordinates).toList();
    if (located.isEmpty || _showList) return;
    if (located.length == 1) {
      _mapCtrl.move(LatLng(located.first.lat!, located.first.lng!), 15);
      return;
    }
    final bounds = LatLngBounds.fromPoints(
      located.map((r) => LatLng(r.lat!, r.lng!)).toList(),
    );
    _mapCtrl.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(48)),
    );
  }

  String _routeProgressText(VendorLiveRider rider) {
    final pending = _pendingStopsFor(rider);
    if (pending.isEmpty) return '';
    final next = _routeOrderedStopIds.isEmpty
        ? pending.first
        : pending.firstWhere((s) => s.id == _routeOrderedStopIds.first, orElse: () => pending.first);
    final distM = _routeDistanceByStop[next.id];
    final dist = distM == null
        ? ''
        : distM < 1000
            ? ' · ${distM.round()} m away'
            : ' · ${(distM / 1000).toStringAsFixed(1)} km away';
    final mine = widget.routeStops.where(
      (s) => s.riderId == rider.riderId || (s.riderId.isEmpty && s.riderName == rider.riderName),
    );
    final doneCount = mine.where((s) => s.isDone).length;
    return '${rider.riderName} · Stop ${doneCount + 1} of ${mine.length} · next ${next.customerName}$dist';
  }

  Future<void> _launchExternalMap({
    double? lat,
    double? lng,
    String address = '',
  }) async {
    final uri = ExternalMapLink.googleMapsNavigateUri(
      lat: lat,
      lng: lng,
      address: address,
    );
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _retryTilesAndRefresh() {
    setState(() {
      _tileError = false;
      _tileResetSeed += 1;
    });
    widget.controller.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final riders = c.riders;
    final located = riders.where((r) => r.hasCoordinates).toList();
    final selected = c.riderById(_selectedRiderId) ??
        (located.isNotEmpty ? located.first : null);
    final t = Curves.easeOutCubic.transform(_animCtrl.value);

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      appBar: AppBar(
        backgroundColor: ShodashaTheme.surfaceOf(context),
        foregroundColor: ShodashaTheme.inkOf(context),
        elevation: 0,
        title: Text(
          vtr('लाइव राइडर मैप', 'Live Rider Fleet'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: _showList ? 'Map view' : 'List view',
            icon: Icon(_showList ? Icons.map_outlined : Icons.list_alt_rounded),
            onPressed: () => setState(() => _showList = !_showList),
          ),
          IconButton(
            tooltip: vtr('रिफ्रेश करें', 'Refresh'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _retryTilesAndRefresh,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: ShodashaTheme.surfaceOf(context),
              border: Border(
                bottom: BorderSide(color: ShodashaTheme.borderOf(context)),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  c.state == VendorStreamState.live
                      ? Icons.wifi_tethering_rounded
                      : Icons.sync_rounded,
                  size: 16,
                  color: c.state == VendorStreamState.live
                      ? ShodashaTheme.successInkOf(context)
                      : ShodashaTheme.warningInkOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.state == VendorStreamState.live
                        ? '${c.liveCount} live · ${c.staleCount} stale · Real-time'
                        : '${c.liveCount} live · ${c.staleCount} stale · Polling',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.inkSecondaryOf(context),
                    ),
                  ),
                ),
                if (!_showList && located.isNotEmpty)
                  TextButton.icon(
                    onPressed: () {
                      setState(() => _followSelected = false);
                      _recenter(riders);
                    },
                    icon: const Icon(Icons.fit_screen_rounded, size: 16),
                    label: const Text('Fit'),
                  ),
              ],
            ),
          ),
          if (!_showList && selected != null && _routeGeometry.length >= 2)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: ShodashaTheme.blueTintOf(context),
              child: Text(
                _routeProgressText(selected),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.inkOf(context),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (_tileError && !_showList)
            Material(
              color: ShodashaTheme.warningTintOf(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: ShodashaTheme.warningInkOf(context),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Map tiles unavailable. Retry or switch to List view.',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    TextButton(
                      onPressed: _retryTilesAndRefresh,
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _showList = true),
                      child: const Text('List view'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _showList
                ? riders.isEmpty
                    ? Center(
                        child: Text(
                          vtr('कोई सक्रिय राइडर नहीं', 'No riders on duty yet'),
                          style: TextStyle(color: ShodashaTheme.mutedOf(context)),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: riders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) => RiderLiveCard(rider: riders[i]),
                      )
                : Stack(
                    children: [
                      RepaintBoundary(
                        child: FlutterMap(
                          mapController: _mapCtrl,
                          options: MapOptions(
                            initialCenter: _initialCenter(riders),
                            initialZoom: located.isNotEmpty ? 13.5 : 5,
                            onTap: (_, _) => setState(() {
                              _selectedRiderId = null;
                              _followSelected = false;
                            }),
                            onMapEvent: (ev) {
                              if (ev.source == MapEventSource.dragStart ||
                                  ev.source == MapEventSource.onDrag ||
                                  ev.source == MapEventSource.doubleTap ||
                                  ev.source == MapEventSource.scrollWheel) {
                                if (_followSelected) {
                                  setState(() => _followSelected = false);
                                }
                              }
                            },
                          ),
                          children: [
                            TileLayer(
                              key: ValueKey('vendor-tiles-$_useOsmFallback-$_tileResetSeed'),
                              urlTemplate: _useOsmFallback
                                  ? 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
                                  : c.mapConfig.rasterTileUrl,
                              userAgentPackageName: 'com.shodasha.vendor_app',
                              tileProvider: _tileProvider,
                              errorTileCallback: (_, _, _) {
                                if (!_useOsmFallback && mounted) {
                                  setState(() => _useOsmFallback = true);
                                } else if (!_tileError && mounted) {
                                  setState(() => _tileError = true);
                                }
                              },
                            ),
                            if (selected != null && selected.trail.length >= 2)
                              PolylineLayer(
                                polylines: [
                                  Polyline(
                                    points: [
                                      for (final pt in selected.trail)
                                        if (pt.length >= 2) LatLng(pt[0], pt[1]),
                                      if (selected.hasCoordinates)
                                        LatLng(selected.lat!, selected.lng!),
                                    ],
                                    strokeWidth: 4.5,
                                    color: const Color(0xFFF97316),
                                  ),
                                ],
                              ),
                            CircleLayer(
                              circles: located
                                  .where((r) => (r.accuracyM ?? 0) > 0 && (r.accuracyM ?? 0) <= 250)
                                  .map((r) {
                                final pos = _lerpPos(r.riderId, t) ??
                                    LatLng(r.lat!, r.lng!);
                                final col = freshnessColorOf(
                                  context,
                                  r.freshness,
                                );
                                return CircleMarker(
                                  point: pos,
                                  radius: r.accuracyM!.clamp(8, 120),
                                  useRadiusInMeter: true,
                                  color: col.withValues(alpha: 0.12),
                                  borderColor: col.withValues(alpha: 0.35),
                                  borderStrokeWidth: 1.5,
                                );
                              }).toList(growable: false),
                            ),
                            if (_routeGeometry.length >= 2)
                              PolylineLayer(
                                polylines: [
                                  Polyline(
                                    points: _routeGeometry,
                                    strokeWidth: 4,
                                    color: ShodashaTheme.blueAccentOf(context),
                                    borderColor: Colors.white,
                                    borderStrokeWidth: 6,
                                  ),
                                ],
                              ),
                            if (selected != null)
                              MarkerLayer(
                                markers: _pendingStopsFor(selected)
                                    .where((s) => s.lat != null && s.lng != null)
                                    .toList()
                                    .asMap()
                                    .entries
                                    .map((e) {
                                  final stop = e.value;
                                  final isNext = _routeOrderedStopIds.isEmpty
                                      ? e.key == 0
                                      : stop.id == _routeOrderedStopIds.first;
                                  final size = isNext ? 30.0 : 24.0;
                                  return Marker(
                                    point: LatLng(stop.lat!, stop.lng!),
                                    width: size,
                                    height: size,
                                    alignment: Alignment.center,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isNext
                                            ? ShodashaTheme.blueAccentOf(context)
                                            : ShodashaTheme.blue,
                                        border: Border.all(color: Colors.white, width: 2),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        '${e.key + 1}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(growable: false),
                              ),
                            MarkerLayer(
                              markers: located.map((r) {
                                final isSel = r.riderId == selected?.riderId;
                                final col = freshnessColorOf(
                                  context,
                                  r.freshness,
                                );
                                final pos = _lerpPos(r.riderId, t) ??
                                    LatLng(r.lat!, r.lng!);
                                final deg =
                                    _lerpDeg(r.riderId, t) ?? (r.headingDeg ?? 0.0);
                                final rad = deg * math.pi / 180.0;
                                final pinSize = isSel ? 46.0 : 38.0;

                                return Marker(
                                  point: pos,
                                  width: pinSize,
                                  height: pinSize,
                                  alignment: Alignment.center,
                                  child: GestureDetector(
                                    onTap: () {
                                      setState(() {
                                        _selectedRiderId = r.riderId;
                                            _routeForRiderId = null;
                                            _routeGeometry = const [];
                                        _followSelected = true;
                                      });
                                      _maybeFetchRoutePlan();
                                      _mapCtrl.move(
                                        pos,
                                        math.max(_mapCtrl.camera.zoom, 15.0),
                                      );
                                    },
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      alignment: Alignment.center,
                                      children: [
                                        if (r.freshness == VendorRiderFreshness.live &&
                                            (r.speedMps ?? 0) >= 0.5)
                                          Transform.rotate(
                                            angle: rad,
                                            child: Transform.translate(
                                              offset: Offset(0, -pinSize / 2 - 4),
                                              child: Icon(
                                                Icons.navigation_rounded,
                                                size: 14,
                                                color: col,
                                              ),
                                            ),
                                          ),
                                        Container(
                                          width: pinSize,
                                          height: pinSize,
                                          decoration: BoxDecoration(
                                            color: col,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white,
                                              width: isSel ? 3 : 2,
                                            ),
                                            boxShadow: const [
                                              BoxShadow(
                                                color: Colors.black26,
                                                blurRadius: 6,
                                                offset: Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                          child: const Icon(
                                            Icons.two_wheeler_rounded,
                                            color: Colors.white,
                                            size: 18,
                                          ),
                                        ),
                                        Positioned(
                                          top: pinSize + 3,
                                          child: Container(
                                            constraints:
                                                const BoxConstraints(maxWidth: 112),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isSel
                                                  ? ShodashaTheme.emeraldDark
                                                  : ShodashaTheme.surfaceOf(
                                                      context,
                                                    ),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: isSel
                                                    ? ShodashaTheme.emeraldDark
                                                    : ShodashaTheme.borderOf(
                                                        context,
                                                      ),
                                              ),
                                            ),
                                            child: Text(
                                              r.riderName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: isSel
                                                    ? Colors.white
                                                    : ShodashaTheme.inkOf(
                                                        context,
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(growable: false),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        right: 8,
                        bottom: 6,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: ShodashaTheme.surfaceOf(
                              context,
                            ).withValues(alpha: 0.88),
                            borderRadius: const BorderRadius.all(
                              Radius.circular(4),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              '© OpenStreetMap · CARTO',
                              style: TextStyle(
                                fontSize: 10,
                                color: ShodashaTheme.mutedOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (located.isEmpty)
                        Positioned(
                          top: 16,
                          left: 16,
                          right: 16,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: ShodashaTheme.surfaceOf(context),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: ShodashaTheme.borderOf(context),
                              ),
                            ),
                            child: Text(
                              riders.isEmpty
                                  ? 'No on-duty riders right now.'
                                  : '${riders.length} rider(s) on duty · Waiting for first GPS fix.',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      if (selected != null)
                        Positioned(
                          left: 16,
                          right: 16,
                          bottom: BottomPadding.of(context, minimum: 16),
                          child: LayeredGlassSurface(
                            borderRadius: 18,
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                RiderLiveCard(rider: selected),
                                if (selected.hasCoordinates ||
                                    _pendingStopsFor(selected).isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      if (selected.hasCoordinates)
                                        JellyMapPill(
                                          icon: Icons.directions_rounded,
                                          label: 'Google Maps · Rider',
                                          foregroundColor:
                                              ShodashaTheme.emeraldDark,
                                          onTap: () => unawaited(
                                            _launchExternalMap(
                                              lat: selected.lat,
                                              lng: selected.lng,
                                            ),
                                          ),
                                        ),
                                      if (_pendingStopsFor(selected)
                                          .isNotEmpty)
                                        JellyMapPill(
                                          icon: Icons.location_on_outlined,
                                          label: 'Next Stop · Google',
                                          onTap: () {
                                            final next =
                                                _pendingStopsFor(selected)
                                                    .first;
                                            unawaited(
                                              _launchExternalMap(
                                                lat: next.lat,
                                                lng: next.lng,
                                                address: next.address,
                                              ),
                                            );
                                          },
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
