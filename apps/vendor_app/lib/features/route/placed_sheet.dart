part of 'route_screen.dart';

class _PlacedSheet extends StatefulWidget {
  const _PlacedSheet({required this.controller});

  final RouteController controller;

  @override
  State<_PlacedSheet> createState() => _PlacedSheetState();
}

class _PlacedSheetState extends State<_PlacedSheet> {
  String? _busyId;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  Future<void> _accept(Map<String, dynamic> o) async {
    final id = (o['order_id'] ?? '') as String;
    if (id.isEmpty || _busyId != null) return;
    setState(() => _busyId = id);
    final ok = await widget.controller.acceptPlaced(id);
    if (!mounted) return;
    setState(() => _busyId = null);
    final notice = widget.controller.acceptNotice;
    // Toast before any pop: the sheet context is deactivated once popped,
    // while the root-overlay toast survives. Keep the sheet open while
    // more placed orders remain to accept.
    showAppToast(
      context,
      notice ?? (ok ? 'Order added to route' : 'Could not accept order'),
      tone: ok ? AppToastTone.success : AppToastTone.error,
    );
    if (ok && widget.controller.placed.isEmpty && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.controller.placed;
    return AppSheet(
      title: 'New orders (${rows.length})',
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Accepting an order adds it to today’s route immediately.',
            style: TextStyle(color: ShodashaTheme.muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${rows[i]['address_label'] ?? rows[i]['order_id'] ?? ''} · ${(rows[i]['n'] as num?)?.toInt() ?? 0} jars',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14.5,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rupees((rows[i]['total'] as num?)?.toInt() ?? 0),
                          style: const TextStyle(
                            color: ShodashaTheme.muted,
                            fontSize: 13,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  AppButton(
                    label: 'Accept',
                    kind: AppButtonKind.primary,
                    expand: false,
                    height: ShodashaTheme.minTarget,
                    busy: _busyId == (rows[i]['order_id'] ?? ''),
                    onPressed: _busyId != null ? null : () => _accept(rows[i]),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
