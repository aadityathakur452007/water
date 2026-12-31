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
        child: LayeredGlassSurface(
          borderRadius: AppGrid.rCard,
          blurSigma: 14,
          fillAlpha: 0.78,
          accentGlow: true,
          padding: const EdgeInsets.all(AppGrid.x2),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: ShodashaTheme.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppGrid.rInner),
                ),
                child: Icon(
                  Icons.replay_rounded,
                  color: ShodashaTheme.blueAccentOf(context),
                  size: 20,
                ),
              ),
              const SizedBox(width: AppGrid.x2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Reorder last delivery',
                      style: ShodashaType.bodyBoldOf(context),
                    ),
                    const SizedBox(height: AppGrid.iconGap),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ShodashaType.micro.copyWith(
                        color: ShodashaTheme.inkSecondaryOf(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppGrid.x1),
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
        AppGrid.page,
        0,
        AppGrid.page,
        AppGrid.x2,
      ),
      child: LayeredGlassSurface(
        borderRadius: AppGrid.rCard,
        blurSigma: 18,
        fillAlpha: 0.76,
        accentGlow: true,
        padding: const EdgeInsets.all(AppGrid.x2),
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
                          : ShodashaTheme.surfaceElevatedOf(context)
                              .withValues(alpha: 0.90),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaced
                          ? Icons.schedule_rounded
                          : Icons.local_shipping_rounded,
                      color: isDispatched
                          ? Colors.white
                          : ShodashaTheme.blueAccentOf(context),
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
                          style: ShodashaType.bodyBoldOf(context).copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          _arrivalSummary(order),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: ShodashaType.micro.copyWith(
                            color: ShodashaTheme.inkSecondaryOf(context),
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
                      color: ShodashaTheme.blueTintOf(context),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      order.itemSummary.isEmpty ? '20L Can' : order.itemSummary,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.blueAccentOf(context),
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
                    color: ShodashaTheme.warningTintOf(context),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ShodashaTheme.warningInkOf(context)
                          .withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.help_outline_rounded,
                        size: 18,
                        color: ShodashaTheme.warningInkOf(context),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Did you order extra water jars?',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: ShodashaTheme.warningInkOf(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Share the OTP below with your rider ONLY if you requested ${order.itemSummary.isEmpty ? 'extra 20L jars' : order.itemSummary}.',
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.35,
                                color: ShodashaTheme.warningInkOf(context),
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
                    color: ShodashaTheme.surfaceElevatedOf(context)
                        .withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ShodashaTheme.blueAccentOf(context)
                          .withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.pin_rounded,
                        color: ShodashaTheme.blueAccentOf(context),
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Delivery OTP',
                          style: ShodashaType.microOf(context).copyWith(
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      Text(
                        order.deliveryOtp!,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.blueAccentOf(context),
                          letterSpacing: 4,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (onTap != null) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onTap,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ShodashaTheme.blueAccentOf(context),
                        backgroundColor: ShodashaTheme.surfaceElevatedOf(
                          context,
                        ).withValues(alpha: 0.85),
                        side: BorderSide(
                          color: ShodashaTheme.blueAccentOf(
                            context,
                          ).withValues(alpha: 0.35),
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
                ),
              ],
            ],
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
    final dangerInk = ShodashaTheme.dangerInkOf(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: ShodashaTheme.surfaceOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
          border: Border.all(
            color: dangerInk.withValues(alpha: 0.4),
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
                    color: ShodashaTheme.dangerTintOf(context),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.error_outline_rounded,
                    color: dangerInk,
                    size: 18,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'DELIVERY ATTEMPT FAILED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: dangerInk,
                          letterSpacing: 0.6,
                        ),
                      ),
                      Text(
                        reasonText,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Our delivery partner was unable to complete the delivery. Tap to view details or contact support.',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.mutedOf(context),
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
                  Text(
                    'Doorstep Payment (COD)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.inkOf(ctx),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Total amount: ₹${(widget.order.totalPaise / 100).toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blueAccentOf(ctx),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Did you pay cash to the delivery partner?',
                    style: TextStyle(
                      fontSize: 14,
                      color: ShodashaTheme.mutedOf(ctx),
                    ),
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
            Text(
              'Water Jar Not Delivered',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.inkOf(ctx),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'We apologize for the delay. How would you like us to proceed?',
              style: TextStyle(
                fontSize: 13,
                color: ShodashaTheme.mutedOf(ctx),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            ListTile(
              leading: Icon(
                Icons.wb_sunny_outlined,
                color: ShodashaTheme.blueAccentOf(ctx),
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
                side: BorderSide(color: ShodashaTheme.borderOf(ctx)),
              ),
              onTap: () => Navigator.of(ctx).pop('reschedule'),
            ),
            if (widget.canManageMoney) ...[
              const SizedBox(height: AppSpacing.sm),
              ListTile(
                leading: Icon(
                  Icons.cancel_outlined,
                  color: ShodashaTheme.dangerInkOf(ctx),
                ),
                title: Text(
                  'Cancel Order',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.dangerInkOf(ctx),
                  ),
                ),
                subtitle: const Text(
                  'Cancel this order with no cancellation fees',
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  side: BorderSide(color: ShodashaTheme.borderOf(ctx)),
                ),
                onTap: () => Navigator.of(ctx).pop('cancel'),
              ),
            ] else ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'Need to cancel? Ask your household Head or Manager.',
                style: TextStyle(
                  fontSize: 12,
                  color: ShodashaTheme.mutedOf(ctx),
                ),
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
    final warningInk = ShodashaTheme.warningInkOf(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(
          color: warningInk.withValues(alpha: 0.45),
          width: 1.5,
        ),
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
                  color: ShodashaTheme.warningTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.help_outline_rounded,
                      size: 14,
                      color: warningInk,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'DELIVERY CHECK',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: warningInk,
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
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Did you receive your 20L water jar?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.inkOf(context),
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
            style: TextStyle(
              fontSize: 12,
              color: ShodashaTheme.mutedOf(context),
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
