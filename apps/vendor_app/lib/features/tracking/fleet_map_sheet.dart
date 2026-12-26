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

class _VendorFleetMapScreenState extends State<VendorFleetMapScreen> {
  final MapController _mapCtrl = MapController();
  bool _showList = false;
  bool _tileError = false;
  String? _selectedRiderId;

  @override
  void initState() {
    super.initState();
    _selectedRiderId = widget.initialRiderId;
    widget.controller.addListener(_onUpdate);
    widget.controller.refresh(silent: true);
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onUpdate);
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
    return const LatLng(20.5937, 78.9629);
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final riders = c.riders;
    final located = riders.where((r) => r.hasCoordinates).toList();
    final selected = c.riderById(_selectedRiderId) ??
        (located.isNotEmpty ? located.first : null);

    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      appBar: AppBar(
        backgroundColor: ShodashaTheme.surface,
        foregroundColor: ShodashaTheme.ink,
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
            onPressed: () => c.refresh(),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: ShodashaTheme.surface,
              border: Border(bottom: BorderSide(color: ShodashaTheme.border)),
            ),
            child: Row(
              children: [
                Icon(
                  c.state == VendorStreamState.live
                      ? Icons.wifi_tethering_rounded
                      : Icons.sync_rounded,
                  size: 16,
                  color: c.state == VendorStreamState.live
                      ? ShodashaTheme.emeraldDark
                      : ShodashaTheme.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.state == VendorStreamState.live
                        ? '${c.liveCount} live · ${c.staleCount} stale · Real-time'
                        : '${c.liveCount} live · ${c.staleCount} stale · Polling',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.inkSecondary,
                    ),
                  ),
                ),
                if (!_showList && located.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _recenter(riders),
                    icon: const Icon(Icons.my_location_rounded, size: 16),
                    label: const Text('Fit'),
                  ),
              ],
            ),
          ),
          if (_tileError && !_showList)
            Material(
              color: ShodashaTheme.warning.withValues(alpha: 0.14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: ShodashaTheme.warning,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Map tiles unavailable. Switch to List view anytime.',
                        style: TextStyle(fontSize: 12.5),
                      ),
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
                          style: const TextStyle(color: ShodashaTheme.muted),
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
                          onTap: (_, _) => setState(() => _selectedRiderId = null),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: c.mapConfig.rasterTileUrl,
                            userAgentPackageName: 'com.shodasha.vendor',
                            errorTileCallback: (_, _, _) {
                              if (!_tileError && mounted) {
                                setState(() => _tileError = true);
                              }
                            },
                          ),
                          MarkerLayer(
                            markers: located.map((r) {
                              final isSel = r.riderId == selected?.riderId;
                              final col = freshnessColor(r.freshness);
                              final pin = Container(
                                width: isSel ? 46 : 38,
                                height: isSel ? 46 : 38,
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
                              );
                              return Marker(
                                point: LatLng(r.lat!, r.lng!),
                                width: isSel ? 120 : 38,
                                height: isSel ? 78 : 38,
                                alignment: Alignment.topCenter,
                                child: GestureDetector(
                                  onTap: () =>
                                      setState(() => _selectedRiderId = r.riderId),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      pin,
                                      if (isSel) ...[
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ShodashaTheme.surface,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: ShodashaTheme.border,
                                            ),
                                          ),
                                          child: Text(
                                            r.riderName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: ShodashaTheme.ink,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            }).toList(growable: false),
                          ),
                        ],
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
                              color: ShodashaTheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: ShodashaTheme.border),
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
