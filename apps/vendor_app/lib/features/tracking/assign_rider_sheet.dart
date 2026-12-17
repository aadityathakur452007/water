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
}) async {
  final result = await showAppSheet<bool>(
    context: context,
    builder: (_) => _AssignRiderSheet(
      api: api,
      stopId: stopId,
      onAssign: onAssign,
      currentRiderId: currentRiderId,
      tracking: tracking,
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
  });

  final ApiClient api;
  final String stopId;
  final Future<bool> Function(String? riderId) onAssign;
  final String? currentRiderId;
  final VendorTrackingController? tracking;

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
    return AppSheet(
      title: vtr('राइडर चुनें', 'Assign rider'),
      onClose: () => Navigator.of(context).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStepContainer(
            stepKey: _loading
                ? 'loading'
                : _error != null
                ? 'error'
                : _riders.isEmpty
                ? 'empty'
                : 'list',
            child: _loading
                ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                      child: CircularProgressIndicator(
                        color: ShodashaTheme.blue,
                      ),
              ),
            )
                : _error != null
                ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                        Text(
                          _error!,
                          style: const TextStyle(color: ShodashaTheme.danger),
                        ),
                  const SizedBox(height: 8),
                  AppButton(
                    label: 'Retry',
                    kind: AppButtonKind.secondary,
                    onPressed: _load,
                  ),
                ],
              ),
            )
                : _riders.isEmpty
                ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No riders added yet. Add a rider from More → Riders first.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: ShodashaTheme.muted,
                      ),
              ),
            )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
            for (final r in _riders) ...[
              Builder(
                builder: (context) {
                            final id = (r['id'] ?? r['rider_id'] ?? '')
                                .toString();
                  final name = (r['name'] ?? 'Rider').toString();
                            final duty = (r['duty_status'] ?? 'off_duty')
                                .toString();
                  final selected = id == widget.currentRiderId;
                  final live = widget.tracking?.riderById(id);

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: selected
                                    ? ShodashaTheme.blueTint
                          : ShodashaTheme.bg,
                      shape: RoundedRectangleBorder(
                        side: BorderSide(
                          color: selected
                                        ? ShodashaTheme.blue
                              : ShodashaTheme.border,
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
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: ShodashaTheme.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                                duty == 'on_duty'
                                                    ? 'On duty'
                                                    : 'Off duty',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: ShodashaTheme.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (live != null) ...[
                                          RiderFreshnessBadge(
                                            freshness: live.freshness,
                                          ),
                                const SizedBox(width: 8),
                              ],
                              if (selected)
                                const Icon(
                                  Icons.check_circle_rounded,
                                            color: ShodashaTheme.blueDark,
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
                  ),
          ),
        ],
      ),
    );
  }
}
