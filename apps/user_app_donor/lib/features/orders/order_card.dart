// Compact glassmorphic donor order card with progressive disclosure.
//
// Active orders show key status + live tracking tap straight to TrackingScreen.
// Past orders stay compact at rest and expand inline on tap with a smooth
// color shift + reveal of #OrderRef, payment state, and View bill / Get help.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../core/utils/date_utils.dart';
import '../../shared/ui/app_button.dart';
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
    final bits = <String>[];
    if (order.refillQty > 0) {
      bits.add('${order.refillQty} × 20L refill');
    }
    if (order.containerQty > 0) {
      bits.add('${order.containerQty} × 20L new jar');
    }
    if (bits.isNotEmpty) return bits.join(' + ');
    final summary = order.itemSummary.trim();
    return summary.isEmpty ? '20L Jar Delivery' : summary;
  }

  String get _orderRef {
    final id = order.id.trim();
    return id.length > 8 ? id.substring(0, 8).toUpperCase() : id;
  }

  bool get _hasWindow => order.windowStart.year > 2000;

  String get _window {
    final start = order.windowStart;
    final end = order.windowEnd;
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
                    ? const [Color(0xFFEFF6FF), Color(0xFFFFFFFF)]
                    : [
                        Colors.white.withValues(alpha: 0.92),
                        const Color(0xFFF8FAFC).withValues(alpha: 0.95),
                      ],
              ),
              border: Border.all(
                color: activeHighlight
                    ? const Color(0xFF93C5FD).withValues(
                        alpha: _expanded ? 0.9 : 0.6,
                      )
                    : Colors.white.withValues(alpha: 0.9),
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
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.ink,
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
                    const Icon(
                      Icons.schedule_outlined,
                      size: 13.5,
                      color: ShodashaTheme.muted,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _hasWindow ? _window : 'Window to be confirmed',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatInr(order.totalPaise),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: ShodashaTheme.ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (_isClosed) ...[
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: ShodashaTheme.muted,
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
                        color: const Color(0xFFE0F2FE),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.key_rounded,
                            size: 14,
                            color: ShodashaTheme.blue,
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'OTP',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.blue,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            order.deliveryOtp!,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          const Spacer(),
                          const Text(
                            'Share with rider',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0369A1),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
        Row(
          children: [
            Text(
              '#$orderRef',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              order.isPaid
                  ? Icons.check_circle_outline
                  : Icons.payments_outlined,
              size: 14,
              color: order.isPaid
                  ? ShodashaTheme.successDark
                  : ShodashaTheme.muted,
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
                  color: order.isPaid
                      ? ShodashaTheme.successDark
                      : const Color(0xFF475569),
                ),
              ),
            ),
          ],
        ),
        if (order.addressLabel.trim().isNotEmpty) ...[
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 14,
                color: ShodashaTheme.muted,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  order.addressLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.muted,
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
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.danger,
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
