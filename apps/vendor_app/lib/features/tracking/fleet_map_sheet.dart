import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import 'rider_live_card.dart';
import 'tracking_controller.dart';
import 'tracking_models.dart';

class VendorFleetMapScreen extends StatefulWidget {
  const VendorFleetMapScreen({
    super.key,
    required this.controller,
    this.initialRiderId,
  });

  final VendorTrackingController controller;
  final String? initialRiderId;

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
  bool _followSelected = true;
  bool _initialFitDone = false;
  String? _selectedRiderId;
  int _tileResetSeed = 0;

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

  void _onUpdate() {
    if (!mounted) return;
    _syncTweens(widget.controller.riders, snap: false);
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
                              key: ValueKey('vendor-tiles-$_tileResetSeed'),
                              urlTemplate: c.mapConfig.rasterTileUrl,
                              userAgentPackageName: 'com.shodasha.vendor_app',
                              tileProvider: _tileProvider,
                              errorTileCallback: (_, _, _) {
                                if (!_tileError && mounted) {
                                  setState(() => _tileError = true);
                                }
                              },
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
                                        _followSelected = true;
                                      });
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
                          child: RiderLiveCard(rider: selected),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
