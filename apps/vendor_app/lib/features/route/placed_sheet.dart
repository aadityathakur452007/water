part of 'route_screen.dart';

class _PlacedSheet extends StatefulWidget {
  const _PlacedSheet({required this.controller});

  final RouteController controller;

  @override
  State<_PlacedSheet> createState() => _PlacedSheetState();
}

class _PlacedSheetState extends State<_PlacedSheet> {
  String? _busyId;
  String? _acceptedId;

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
    if (id.isEmpty || _busyId != null || _acceptedId != null) return;
    setState(() => _busyId = id);
    final ok = await widget.controller.acceptPlaced(id);
    if (!mounted) return;
    final notice = widget.controller.acceptNotice;
    if (ok) {
      setState(() {
        _busyId = null;
        _acceptedId = id;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      Navigator.of(context).pop();
      return;
    }
    setState(() => _busyId = null);
    showAppToast(
      context,
      notice ?? 'Could not accept order',
      tone: AppToastTone.error,
    );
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
          Text(
            'Accepting an order adds it to today’s route immediately.',
            style: TextStyle(color: ShodashaTheme.mutedOf(context), fontSize: 13),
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
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: ShodashaTheme.inkOf(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rupees((rows[i]['total'] as num?)?.toInt() ?? 0),
                          style: TextStyle(
                            color: ShodashaTheme.mutedOf(context),
                            fontSize: 13,
                            fontFeatures: const [FontFeature.tabularFigures()],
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
                    height: 44,
                    busy: _busyId == (rows[i]['order_id'] ?? ''),
                    success: _acceptedId == (rows[i]['order_id'] ?? ''),
                    busyLabel: 'Accepting…',
                    successLabel: 'Accepted',
                    onPressed: (_busyId != null || _acceptedId != null)
                        ? null
                        : () => _accept(rows[i]),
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
