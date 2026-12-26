// ignore_for_file: deprecated_member_use

part of '../customer_home_screen.dart';

class _QuickReorderCard extends StatefulWidget {
  const _QuickReorderCard({required this.order, required this.onReorder});

  final Order order;
  final VoidCallback onReorder;

  @override
  State<_QuickReorderCard> createState() => _QuickReorderCardState();
}

class _QuickReorderCardState extends State<_QuickReorderCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final summary = widget.order.itemSummary.isEmpty
        ? 'last order'
        : widget.order.itemSummary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onReorder();
      },
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.975 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFEFF6FF), Color(0xFFFFFFFF)],
            ),
            border: Border.all(color: const Color(0xFFBAE6FD)),
            boxShadow: [
              BoxShadow(
                color: ShodashaTheme.blue.withValues(alpha: 0.08),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: ShodashaTheme.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.replay_rounded,
                  color: ShodashaTheme.blue,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Reorder last delivery',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: 'Reorder',
                kind: AppButtonKind.primary,
                skyBlue: true,
                expand: false,
                height: 40,
                onPressed: widget.onReorder,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _arrivalSummary(Order order) {
  if (order.state == OrderState.placed) {
    return 'Waiting for vendor response · Can arrive today if available, else tomorrow (7 AM – 12 PM)';
  }
  final localWin = order.windowStart.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final winDay = DateTime(localWin.year, localWin.month, localWin.day);
  if (winDay == today) {
    return 'Arriving Today · Morning 7 AM – 12 PM';
  }
  if (winDay == today.add(const Duration(days: 1))) {
    return 'Arriving Tomorrow · Morning 7 AM – 12 PM';
  }
  return 'Morning delivery · 7 AM – 12 PM';
}

class _ActiveDeliveryCard extends StatelessWidget {
  const _ActiveDeliveryCard({required this.order, this.onTap});

  final Order order;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasOtp = order.deliveryOtp != null && order.deliveryOtp!.isNotEmpty;
    final isDispatched = order.state == OrderState.dispatched;
    final isPlaced = order.state == OrderState.placed;
    final headline = isPlaced
        ? 'Waiting for vendor'
        : isDispatched
        ? 'Out for delivery'
        : orderStateLabel(order.state);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isDispatched
                ? ShodashaTheme.blue.withValues(alpha: 0.45)
                : const Color(0xFFBAE6FD),
            width: isDispatched ? 1.4 : 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.10),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isDispatched
                          ? ShodashaTheme.blue
                          : Colors.white.withValues(alpha: 0.90),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaced
                          ? Icons.schedule_rounded
                          : Icons.local_shipping_rounded,
                      color: isDispatched ? Colors.white : ShodashaTheme.blue,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headline,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          _arrivalSummary(order),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF475569),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.blue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      order.itemSummary.isEmpty ? '20L Can' : order.itemSummary,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.blue,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasOtp && order.isExtraJarOrder) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.help_outline_rounded,
                        size: 18,
                        color: Color(0xFFB45309),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Did you order extra water jars?',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF92400E),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Share the OTP below with your rider ONLY if you requested ${order.itemSummary.isEmpty ? 'extra 20L jars' : order.itemSummary}.',
                              style: const TextStyle(
                                fontSize: 11.5,
                                height: 1.35,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (hasOtp) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ShodashaTheme.blue.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.pin_rounded,
                        color: ShodashaTheme.blue,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Delivery OTP',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ),
                      Text(
                        order.deliveryOtp!,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.blue,
                          letterSpacing: 4,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (onTap != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: onTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ShodashaTheme.blue,
                      backgroundColor: Colors.white.withValues(alpha: 0.85),
                      side: BorderSide(
                        color: ShodashaTheme.blue.withValues(alpha: 0.35),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.near_me_outlined, size: 18),
                    label: const Text(
                      'Track delivery',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FailedDeliveryNoticeCard extends StatelessWidget {
  const _FailedDeliveryNoticeCard({required this.order, this.onTap});

  final Order order;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reasonText =
        (order.failureReason != null && order.failureReason!.isNotEmpty)
        ? formatFailureReason(order.failureReason)
        : 'Delivery could not be completed';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: ShodashaTheme.surface,
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
          border: Border.all(
            color: ShodashaTheme.danger.withValues(alpha: 0.35),
            width: 1.2,
          ),
          boxShadow: ShodashaTheme.subtleCardShadow,
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.danger.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    color: ShodashaTheme.danger,
                    size: 18,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DELIVERY ATTEMPT FAILED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.danger,
                          letterSpacing: 0.6,
                        ),
                      ),
                      Text(
                        reasonText,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Our delivery partner was unable to complete the delivery. Tap to view details or contact support.',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                label: 'View order details',
                kind: AppButtonKind.secondary,
                icon: Icons.info_outline_rounded,
                onPressed: onTap,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaleDeliveryReconciliationCard extends StatefulWidget {
  const _StaleDeliveryReconciliationCard({
    required this.order,
    required this.controller,
    required this.onCompleted,
    this.canManageMoney = true,
  });

  final Order order;
  final OrdersController controller;
  final VoidCallback onCompleted;
  final bool canManageMoney;

  @override
  State<_StaleDeliveryReconciliationCard> createState() =>
      _StaleDeliveryReconciliationCardState();
}

class _StaleDeliveryReconciliationCardState
    extends State<_StaleDeliveryReconciliationCard> {
  bool _busy = false;

  Future<void> _handleYesReceived() async {
    final isCod = widget.order.paymentMode.toLowerCase() == 'cod';
    bool cashPaid = widget.canManageMoney;

    if (widget.canManageMoney && isCod && widget.order.totalPaise > 0) {
      final picked = await showAppSheet<bool>(
        context: context,
        expandable: false,
        builder: (ctx) {
          bool paid = true;
          return StatefulBuilder(
            builder: (ctx, setS) => Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Doorstep Payment (COD)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Total amount: ₹${(widget.order.totalPaise / 100).toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const Text(
                    'Did you pay cash to the delivery partner?',
                    style: TextStyle(fontSize: 14, color: ShodashaTheme.muted),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RadioListTile<bool>(
                    value: true,
                    groupValue: paid,
                    onChanged: (v) => setS(() => paid = v ?? true),
                    title: const Text('Yes, I paid cash to delivery partner'),
                  ),
                  RadioListTile<bool>(
                    value: false,
                    groupValue: paid,
                    onChanged: (v) => setS(() => paid = v ?? false),
                    title: const Text('No, add to my next water bill'),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: 'Confirm & Complete',
                      onPressed: () => Navigator.of(ctx).pop(paid),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
      if (picked == null || !mounted) return;
      cashPaid = picked;
    }

    setState(() => _busy = true);
    final ok = await widget.controller.confirmDelivery(
      widget.order.id,
      received: true,
      cashPaid: cashPaid,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showAppToast(
        context,
        widget.canManageMoney
            ? 'Delivery confirmed! 20L jar added to your account.'
            : 'Delivery confirmed! Your household Head can settle in Wallet.',
        tone: AppToastTone.success,
      );
      widget.onCompleted();
    } else {
      showAppToast(
        context,
        'Could not confirm delivery. Please try again.',
        tone: AppToastTone.error,
      );
    }
  }

  Future<void> _handleNotReceived() async {
    final action = await showAppSheet<String>(
      context: context,
      expandable: false,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Water Jar Not Delivered',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'We apologize for the delay. How would you like us to proceed?',
              style: TextStyle(fontSize: 13, color: ShodashaTheme.muted),
            ),
            const SizedBox(height: AppSpacing.lg),
            ListTile(
              leading: const Icon(
                Icons.wb_sunny_outlined,
                color: ShodashaTheme.blue,
              ),
              title: const Text(
                'Deliver Today Morning',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Reschedule to today morning route (7 AM - 12 PM)',
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                side: const BorderSide(color: ShodashaTheme.border),
              ),
              onTap: () => Navigator.of(ctx).pop('reschedule'),
            ),
            if (widget.canManageMoney) ...[
              const SizedBox(height: AppSpacing.sm),
              ListTile(
                leading: const Icon(
                  Icons.cancel_outlined,
                  color: ShodashaTheme.danger,
                ),
                title: const Text(
                  'Cancel Order',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.danger,
                  ),
                ),
                subtitle: const Text(
                  'Cancel this order with no cancellation fees',
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  side: const BorderSide(color: ShodashaTheme.border),
                ),
                onTap: () => Navigator.of(ctx).pop('cancel'),
              ),
            ] else ...[
              const SizedBox(height: AppSpacing.md),
              const Text(
                'Need to cancel? Ask your household Head or Manager.',
                style: TextStyle(fontSize: 12, color: ShodashaTheme.muted),
              ),
            ],
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;
    if (action == 'cancel') {
      final confirmCancel = await showConfirmSheet(
        context: context,
        title: 'Cancel this order?',
        message:
            'This cancels the unconfirmed delivery with no cancellation fee.',
        confirmLabel: 'Yes, cancel order',
        cancelLabel: 'Keep order',
        destructive: true,
      );
      if (confirmCancel != true || !mounted) return;
    }
    setState(() => _busy = true);
    final ok = await widget.controller.confirmDelivery(
      widget.order.id,
      received: false,
      rescheduleToday: action == 'reschedule',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      showAppToast(
        context,
        action == 'reschedule'
            ? 'Order rescheduled for today morning route!'
            : 'Order cancelled successfully.',
        tone: AppToastTone.success,
      );
      widget.onCompleted();
    } else {
      showAppToast(
        context,
        'Could not update order. Please try again.',
        tone: AppToastTone.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(color: ShodashaTheme.solarBorder, width: 1.5),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: ShodashaTheme.solarTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.help_outline_rounded,
                      size: 14,
                      color: ShodashaTheme.warning,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'DELIVERY CHECK',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.warning,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Order #${widget.order.id.length > 8 ? widget.order.id.substring(0, 8).toUpperCase() : widget.order.id}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Did you receive your 20L water jar?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            () {
              final qty = (widget.order.containerQty + widget.order.refillQty)
                  .clamp(1, 99);
              final amt = widget.order.totalPaise > 0
                  ? ' · ${formatRupees(widget.order.totalPaise)}'
                  : '';
              final pay = widget.order.isPaid
                  ? ' · Already paid'
                  : widget.order.paymentMode.toLowerCase() == 'cod'
                  ? ' · Cash on delivery'
                  : '';
              return '$qty × 20L Container$amt$pay — scheduled for a prior day. '
                  'Confirm if the delivery partner handed it over.';
            }(),
            style: const TextStyle(
              fontSize: 12,
              color: ShodashaTheme.muted,
              height: 1.35,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Yes, received',
                  busy: _busy,
                  busyLabel: 'Confirming…',
                  kind: AppButtonKind.primary,
                  icon: Icons.check_circle_outline_rounded,
                  onPressed: _busy ? null : _handleYesReceived,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppButton(
                  label: 'No, not yet',
                  kind: AppButtonKind.secondary,
                  icon: Icons.highlight_off_rounded,
                  onPressed: _busy ? null : _handleNotReceived,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
