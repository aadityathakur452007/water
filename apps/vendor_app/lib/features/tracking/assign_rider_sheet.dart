import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../../core/vendor_locale.dart';
import 'rider_live_card.dart';
import 'tracking_controller.dart';

Future<bool> showAssignRiderSheet({
  required BuildContext context,
  required ApiClient api,
  required String stopId,
  required Future<bool> Function(String? riderId) onAssign,
  String? currentRiderId,
  VendorTrackingController? tracking,
  String? title,
  String? subtitle,
}) async {
  final result = await showAppSheet<bool>(
    context: context,
    builder: (_) => _AssignRiderSheet(
      api: api,
      stopId: stopId,
      onAssign: onAssign,
      currentRiderId: currentRiderId,
      tracking: tracking,
      title: title,
      subtitle: subtitle,
    ),
  );
  return result == true;
}

class _AssignRiderSheet extends StatefulWidget {
  const _AssignRiderSheet({
    required this.api,
    required this.stopId,
    required this.onAssign,
    this.currentRiderId,
    this.tracking,
    this.title,
    this.subtitle,
  });

  final ApiClient api;
  final String stopId;
  final Future<bool> Function(String? riderId) onAssign;
  final String? currentRiderId;
  final VendorTrackingController? tracking;
  final String? title;
  final String? subtitle;

  @override
  State<_AssignRiderSheet> createState() => _AssignRiderSheetState();
}

class _AssignRiderSheetState extends State<_AssignRiderSheet> {
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _riders = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await widget.api.listRiders();
      final items = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);
      if (mounted) {
        setState(() {
          _riders = items;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not load riders';
          _loading = false;
        });
      }
    }
  }

  Future<void> _pick(String? riderId) async {
    if (_saving) return;
    setState(() => _saving = true);
    final ok = await widget.onAssign(riderId);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = ShodashaTheme.mutedOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final successInk = ShodashaTheme.successInkOf(context);
    return AppSheet(
      title: widget.title ?? vtr('राइडर चुनें', 'Assign rider'),
      onClose: () => Navigator.of(context).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
            Text(
              widget.subtitle!,
              style: TextStyle(fontSize: 13, color: muted),
            ),
            const SizedBox(height: 10),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: CircularProgressIndicator(color: ShodashaTheme.emerald),
              ),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                  Text(_error!, style: TextStyle(color: dangerInk)),
                  const SizedBox(height: 8),
                  AppButton(
                    label: 'Retry',
                    kind: AppButtonKind.secondary,
                    onPressed: _load,
                  ),
                ],
              ),
            )
          else if (_riders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No riders added yet. Add a rider from More → Riders first.',
                style: TextStyle(fontSize: 13.5, color: muted),
              ),
            )
          else ...[
            for (final r in _riders) ...[
              Builder(
                builder: (context) {
                  final id = (r['id'] ?? r['rider_id'] ?? '').toString();
                  final name = (r['name'] ?? 'Rider').toString();
                  final duty = (r['duty_status'] ?? 'off_duty').toString();
                  final activeStops = (r['active_stops'] as num?)?.toInt() ?? 0;
                  final statusLabel = duty == 'on_duty' ? 'On duty' : 'Off duty';
                  final loadLabel = activeStops == 1
                      ? '$statusLabel · 1 stop'
                      : activeStops > 1
                      ? '$statusLabel · $activeStops stops'
                      : statusLabel;
                  final selected = id == widget.currentRiderId;
                  final live = widget.tracking?.riderById(id);

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: selected
                          ? ShodashaTheme.successTintOf(context)
                          : ShodashaTheme.bgOf(context),
                      shape: RoundedRectangleBorder(
                        side: BorderSide(
                          color: selected
                              ? successInk
                              : ShodashaTheme.borderOf(context),
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: InkWell(
                        onTap: _saving ? null : () => _pick(id),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      loadLabel,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: muted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (live != null) ...[
                                RiderFreshnessBadge(freshness: live.freshness),
                                const SizedBox(width: 8),
                              ],
                              if (selected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: successInk,
                                  size: 20,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
            if (widget.currentRiderId != null &&
                widget.currentRiderId!.isNotEmpty) ...[
              const SizedBox(height: 4),
              AppButton(
                label: 'Unassign rider',
                kind: AppButtonKind.secondary,
                onPressed: _saving ? null : () => _pick(null),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
