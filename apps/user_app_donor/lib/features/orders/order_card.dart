// Compact glassmorphic donor order card with progressive disclosure.
//
// Active orders show key status + live tracking tap straight to TrackingScreen.
// Past orders stay compact at rest and expand inline on tap with a smooth
// color shift + reveal of #OrderRef, payment state, and View bill / Get help.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/status_pill.dart';
import 'orders_controller.dart';

class DonorOrderCard extends StatefulWidget {
  const DonorOrderCard({
    super.key,
    required this.order,
    required this.onTrack,
    required this.onBill,
    this.onSupport,
  });

  final Order order;
  final VoidCallback onTrack;
  final VoidCallback onBill;
  final VoidCallback? onSupport;

  @override
  State<DonorOrderCard> createState() => _DonorOrderCardState();
}

class _DonorOrderCardState extends State<DonorOrderCard> {
  bool _expanded = false;
  bool _pressed = false;

  Order get order => widget.order;

  bool get _isDelivered => order.state == OrderState.delivered;
  bool get _isClosed =>
      _isDelivered ||
      order.state == OrderState.cancelled ||
      order.state == OrderState.rejected ||
      order.state == OrderState.failed;

  bool get _needsHelp =>
      order.state == OrderState.rejected || order.state == OrderState.failed;

  String get _title {
    final total = order.refillQty + order.containerQty;
    if (total > 0) return '$total × 20L Water Container';
    final summary = order.itemSummary.trim();
    return summary.isEmpty ? '20L Water Container' : summary;
  }

  String get _orderRef {
    final id = order.id.trim();
    return id.length > 8 ? id.substring(0, 8).toUpperCase() : id;
  }

  bool get _hasWindow => order.windowStart.year > 2000;

  String get _window {
    final start = order.windowStart.toLocal();
    final end = order.windowEnd?.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final day =
        '${kShortWeekdays[start.weekday - 1]}, ${start.day} ${kShortMonths[start.month - 1]}';
    final from = '${two(start.hour)}:${two(start.minute)}';
    if (end == null) return '$day · from $from';
    return '$day · $from–${two(end.hour)}:${two(end.minute)}';
  }

  (StatusPillTone, IconData) get _statusTone => switch (order.state) {
    OrderState.delivered => (
      StatusPillTone.success,
      Icons.check_circle_outline,
    ),
    OrderState.cancelled => (StatusPillTone.neutral, Icons.block_outlined),
    OrderState.rejected ||
    OrderState.failed => (StatusPillTone.danger, Icons.error_outline),
    OrderState.dispatched || OrderState.assigned => (
      StatusPillTone.warning,
      Icons.local_shipping_outlined,
    ),
    _ => (StatusPillTone.info, Icons.schedule_outlined),
  };

  void _handleTap() {
    HapticFeedback.selectionClick();
    if (!_isClosed) {
      widget.onTrack();
      return;
    }
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final (tone, icon) = _statusTone;
    final activeHighlight = !_isClosed || _expanded;
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: _handleTap,
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? 0.982 : 1.0,
          duration: Duration(milliseconds: _pressed ? 100 : 160),
          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: const Cubic(0.23, 1.0, 0.32, 1.0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: _expanded
                    ? [
                        ShodashaTheme.softBlueTintOf(context),
                        ShodashaTheme.surfaceElevatedOf(context),
                      ]
                    : [
                        ShodashaTheme.surfaceElevatedOf(context),
                        ShodashaTheme.surfaceOf(context),
                      ],
              ),
              border: Border.all(
                color: activeHighlight
                    ? accent.withValues(alpha: _expanded ? 0.8 : 0.45)
                    : ShodashaTheme.borderOf(context),
                width: _expanded ? 1.3 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(
                    alpha: activeHighlight ? 0.10 : 0.05,
                  ),
                  blurRadius: activeHighlight ? 18 : 12,
                  offset: const Offset(0, 5),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: ink,
                          letterSpacing: -0.25,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: orderStateLabel(order.state),
                      tone: tone,
                      icon: icon,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.schedule_outlined,
                      size: 13.5,
                      color: muted,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _hasWindow ? _window : 'Window to be confirmed',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatInr(order.totalPaise),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (_isClosed) ...[
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: muted,
                        ),
                      ),
                    ],
                  ],
                ),
                if (!_isClosed) ...[
                  if (order.deliveryOtp != null &&
                      order.deliveryOtp!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: ShodashaTheme.softBlueTintOf(context),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.key_rounded,
                            size: 14,
                            color: accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'OTP',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            order.deliveryOtp!,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3,
                              color: ink,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'Share with rider',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [ShodashaTheme.blue, Color(0xFF0284C7)],
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.near_me_rounded,
                          size: 15,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Track live order',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                AnimatedSize(
                  duration: Duration(milliseconds: reduceMotion ? 0 : 220),
                  curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                  alignment: Alignment.topCenter,
                  child: _isClosed && _expanded
                      ? _ExpandedPastDetails(
                          orderRef: _orderRef,
                          order: order,
                          needsHelp: _needsHelp,
                          onBill: widget.onBill,
                          onSupport: widget.onSupport,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpandedPastDetails extends StatelessWidget {
  const _ExpandedPastDetails({
    required this.orderRef,
    required this.order,
    required this.needsHelp,
    required this.onBill,
    this.onSupport,
  });

  final String orderRef;
  final Order order;
  final bool needsHelp;
  final VoidCallback onBill;
  final VoidCallback? onSupport;

  @override
  Widget build(BuildContext context) {
    final muted = ShodashaTheme.mutedOf(context);
    final inkSec = ShodashaTheme.inkSecondaryOf(context);
    final successInk = ShodashaTheme.successInkOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: ShodashaTheme.borderOf(context)),
        ),
        Row(
          children: [
            Text(
              '#$orderRef',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: inkSec,
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              order.isPaid
                  ? Icons.check_circle_outline
                  : Icons.payments_outlined,
              size: 14,
              color: order.isPaid ? successInk : muted,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                order.paymentLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: order.isPaid ? successInk : inkSec,
                ),
              ),
            ),
          ],
        ),
        if (order.addressLabel.trim().isNotEmpty) ...[
          const SizedBox(height: 5),
          Row(
            children: [
              Icon(
                Icons.location_on_outlined,
                size: 14,
                color: muted,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  order.addressLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (order.state == OrderState.failed) ...[
          const SizedBox(height: 8),
          Text(
            (order.failureReason != null && order.failureReason!.isNotEmpty)
                ? 'Delivery failed: ${formatFailureReason(order.failureReason)}'
                : 'Delivery could not be completed. Please contact support.',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.dangerInkOf(context),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'View bill',
                kind: AppButtonKind.secondary,
                onPressed: onBill,
              ),
            ),
            if (needsHelp && onSupport != null) ...[
              const SizedBox(width: 8),
              Expanded(
                child: AppButton(
                  label: 'Get help',
                  kind: AppButtonKind.ghost,
                  onPressed: onSupport,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
