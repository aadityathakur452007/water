import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

/// Reference vertical route timeline row modeled on the route reference UI:
/// - Left vertical track: vehicle/node dot + active progress bar or dashed line
/// - Center: timestamp/window, customer name, jars + payment + status
/// - Right: house/shop status icon + quick action icons (Navigate / Call / WhatsApp)
class RouteTimelineStopRow extends StatelessWidget {
  const RouteTimelineStopRow({
    super.key,
    required this.seq,
    required this.customerName,
    required this.address,
    required this.timeLabel,
    required this.metaLine,
    this.moneyLabel = '',
    this.noOtpBadge = false,
    required this.isFirst,
    required this.isLast,
    required this.isNextActive,
    required this.isDone,
    required this.isCancelled,
    required this.isFailed,
    this.landmark = '',
    this.pinMissing = false,
    this.queuedOffline = false,
    this.onTapStop,
    this.onDeliver,
    this.onNavigate,
    this.onCall,
    this.onWhatsApp,
  });

  final int seq;
  final String customerName;
  final String address;
  final String timeLabel;
  final String metaLine;
  final String moneyLabel;
  final bool noOtpBadge;
  final bool isFirst;
  final bool isLast;
  final bool isNextActive;
  final bool isDone;
  final bool isCancelled;
  final bool isFailed;
  final String landmark;
  final bool pinMissing;
  final bool queuedOffline;
  final VoidCallback? onTapStop;
  final VoidCallback? onDeliver;
  final VoidCallback? onNavigate;
  final VoidCallback? onCall;
  final VoidCallback? onWhatsApp;

  @override
  Widget build(BuildContext context) {
    const activeOrange = Color(0xFFF97316);
    final accent = isNextActive
        ? activeOrange
        : isDone
        ? ShodashaTheme.successInkOf(context)
        : (isCancelled || isFailed)
        ? ShodashaTheme.dangerInkOf(context)
        : ShodashaTheme.mutedOf(context);
    final lineMuted = ShodashaTheme.borderOf(context);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left Route Track Column
          SizedBox(
            width: 36,
            child: Column(
              children: [
                if (!isFirst)
                  SizedBox(
                    width: 4,
                    height: 14,
                    child: CustomPaint(
                      painter: _TrackSegmentPainter(
                        color: isDone || isNextActive ? activeOrange : lineMuted,
                        dashed: !(isDone || isNextActive),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 14),
                Container(
                  width: isNextActive ? 24 : 20,
                  height: isNextActive ? 24 : 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDone
                        ? ShodashaTheme.success
                        : (isCancelled || isFailed)
                        ? ShodashaTheme.danger
                        : isNextActive
                        ? activeOrange
                        : ShodashaTheme.surfaceOf(context),
                    border: Border.all(
                      color: isDone
                          ? ShodashaTheme.success
                          : (isCancelled || isFailed)
                          ? ShodashaTheme.danger
                          : isNextActive
                          ? Colors.white
                          : ShodashaTheme.mutedOf(context),
                      width: isNextActive ? 3 : 2,
                    ),
                    boxShadow: isNextActive
                        ? [
                            BoxShadow(
                              color: activeOrange.withValues(alpha: 0.35),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: isDone
                      ? const Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: Colors.white,
                        )
                      : (isCancelled || isFailed)
                      ? const Icon(
                          Icons.close_rounded,
                          size: 12,
                          color: Colors.white,
                        )
                      : isNextActive
                      ? const Icon(
                          Icons.local_shipping_rounded,
                          size: 12,
                          color: Colors.white,
                        )
                      : Text(
                          '$seq',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.inkOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
                if (!isLast)
                  Expanded(
                    child: SizedBox(
                      width: 4,
                      child: CustomPaint(
                        painter: _TrackSegmentPainter(
                          color: isDone ? ShodashaTheme.success : lineMuted,
                          dashed: !isDone,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Right Stop Card
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: isNextActive
                    ? ShodashaTheme.surfaceOf(context)
                    : ShodashaTheme.surfaceOf(context).withValues(alpha: 0.86),
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  onTap: onTapStop,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isNextActive
                            ? activeOrange.withValues(alpha: 0.55)
                            : ShodashaTheme.borderOf(context),
                        width: isNextActive ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (timeLabel.isNotEmpty)
                                    Text(
                                      timeLabel,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: accent,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  const SizedBox(height: 2),
                                  Text(
                                    customerName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: ShodashaType.bodyBoldOf(context),
                                  ),
                                  const SizedBox(height: 2),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 2,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        metaLine,
                                        style: ShodashaType.micro.copyWith(
                                          color: ShodashaTheme.inkSecondaryOf(
                                            context,
                                          ),
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      if (moneyLabel.isNotEmpty)
                                        Text(
                                          moneyLabel,
                                          style: ShodashaType.micro.copyWith(
                                            color: (isCancelled || isFailed)
                                                ? ShodashaTheme.dangerInkOf(context)
                                                : isDone
                                                ? ShodashaTheme.successInkOf(context)
                                                : ShodashaTheme.blueAccentOf(context),
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      if (noOtpBadge)
                                        Text(
                                          'No OTP',
                                          style: ShodashaType.micro.copyWith(
                                            color: ShodashaTheme.warningInkOf(context),
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Reference Building / House status illustration
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: isNextActive
                                    ? activeOrange.withValues(alpha: 0.14)
                                    : isDone
                                    ? ShodashaTheme.successTintOf(context)
                                    : ShodashaTheme.surfaceElevatedOf(context),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                isDone
                                    ? Icons.verified_rounded
                                    : isNextActive
                                    ? Icons.storefront_rounded
                                    : Icons.home_rounded,
                                size: 22,
                                color: isNextActive
                                    ? activeOrange
                                    : isDone
                                    ? ShodashaTheme.successInkOf(context)
                                    : ShodashaTheme.mutedOf(context),
                              ),
                            ),
                          ],
                        ),
                        if (address.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: ShodashaType.micro.copyWith(
                              color: ShodashaTheme.mutedOf(context),
                            ),
                          ),
                          if (landmark.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                landmark,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                              ),
                            ),
                        ],
                        if (pinMissing || queuedOffline) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            children: [
                              if (pinMissing)
                                Text(
                                  'Pin missing · tap stop to set GPS',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: ShodashaTheme.warningInkOf(context),
                                  ),
                                ),
                              if (queuedOffline)
                                Text(
                                  'Queued offline',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: ShodashaTheme.warningInkOf(context),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (onDeliver != null ||
                            onNavigate != null ||
                            onCall != null ||
                            onWhatsApp != null) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              if (onDeliver != null)
                                Expanded(
                                  child: AppGradientButton(
                                    label: 'Mark Delivered',
                                    icon: Icons.check_rounded,
                                    onTap: onDeliver,
                                  ),
                                )
                              else if (onWhatsApp != null)
                                Expanded(
                                  child: AppButton(
                                    label: 'Send WhatsApp',
                                    kind: AppButtonKind.secondary,
                                    icon: Icons.chat_rounded,
                                    onPressed: onWhatsApp,
                                  ),
                                )
                              else
                                const Spacer(),
                              if (onNavigate != null) ...[
                                const SizedBox(width: 8),
                                SkyBubbleIconButton(
                                  icon: Icons.navigation_rounded,
                                  tooltip: 'Navigate',
                                  size: 42,
                                  iconSize: 18,
                                  onPressed: onNavigate,
                                ),
                              ],
                              if (onCall != null) ...[
                                const SizedBox(width: 6),
                                SkyBubbleIconButton(
                                  icon: Icons.call_rounded,
                                  tooltip: 'Call customer',
                                  size: 42,
                                  iconSize: 18,
                                  onPressed: onCall,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrackSegmentPainter extends CustomPainter {
  _TrackSegmentPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    if (!dashed) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      return;
    }
    const dash = 5.0;
    const gap = 4.0;
    double y = 2;
    while (y < size.height) {
      final end = (y + dash).clamp(0.0, size.height);
      canvas.drawLine(Offset(x, y), Offset(x, end), paint);
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _TrackSegmentPainter old) =>
      old.color != color || old.dashed != dashed;
}
