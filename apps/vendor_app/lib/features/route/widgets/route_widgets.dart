part of '../route_screen.dart';

class _PressableStopCard extends StatefulWidget {
  const _PressableStopCard({
    required this.enabled,
    required this.onTap,
    required this.color,
    required this.borderColor,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onTap;
  final Color color;
  final Color borderColor;
  final Widget child;

  @override
  State<_PressableStopCard> createState() => _PressableStopCardState();
}

class _PressableStopCardState extends State<_PressableStopCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled
          ? (_) => setState(() => _pressed = true)
          : null,
      onPointerUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      onPointerCancel: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      child: AnimatedScale(
        scale: _pressed && widget.enabled && !reduceMotion ? 0.985 : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 100 : 180),
        curve: AppMotion.easeOut,
        child: Material(
          color: widget.color,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: widget.borderColor),
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          ),
          child: InkWell(
            onTap: widget.enabled
                ? () {
                    HapticFeedback.selectionClick();
                    widget.onTap();
                  }
                : null,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _ExtraRequestsSheet extends StatefulWidget {
  const _ExtraRequestsSheet({required this.controller});

  final RouteController controller;

  @override
  State<_ExtraRequestsSheet> createState() => _ExtraRequestsSheetState();
}

class _ExtraRequestsSheetState extends State<_ExtraRequestsSheet> {
  String? _busyId;

  Future<void> _decide(String id, bool approve) async {
    if (_busyId != null) return;
    setState(() => _busyId = id);
    final ok = await widget.controller.decideExtraRequest(id, approve);
    if (!mounted) return;
    setState(() => _busyId = null);
    showAppToast(
      context,
      ok
          ? (approve
              ? 'Extra jars approved for today'
              : 'Extra jar request declined')
          : 'Could not update request',
      tone: ok ? AppToastTone.success : AppToastTone.error,
    );
    if (ok && widget.controller.extraRequests.isEmpty) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final bg = ShodashaTheme.bgOf(context);
    final border = ShodashaTheme.borderOf(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final requests = widget.controller.extraRequests;
        return AppSheet(
          title: 'Extra jar requests (${requests.length})',
          onClose: () => Navigator.of(context).pop(),
          child: requests.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No pending extra jar requests.',
                    style: TextStyle(color: muted),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final req in requests) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius:
                              BorderRadius.circular(ShodashaTheme.radius),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${req['customer_name'] ?? 'Customer'} · +${req['requested_qty'] ?? 1} jars',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: ink,
                              ),
                            ),
                            if ((req['note'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                req['note'].toString(),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: muted,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: AppButton(
                                    label: 'Decline',
                                    kind: AppButtonKind.secondary,
                                    height: 48,
                                    onPressed: _busyId != null
                                        ? null
                                        : () => _decide(
                                              (req['id'] ?? '').toString(),
                                              false,
                                            ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: AppButton(
                                    label: 'Approve',
                                    kind: AppButtonKind.primary,
                                    height: 48,
                                    busy:
                                        _busyId == (req['id'] ?? '').toString(),
                                    busyLabel: 'Approving…',
                                    onPressed: _busyId != null
                                        ? null
                                        : () => _decide(
                                              (req['id'] ?? '').toString(),
                                              true,
                                            ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}
