// Order confirmation (server truth, clean mobile receipt).
//
// Shows delivery window, amount, address, and payment instruction.
// Technical raw 36-char UUIDs are hidden from the primary receipt,
// rendered only as a quiet 8-char reference at the bottom.
// Primary action uses canonical AppButton.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import 'booking_controller.dart';
import 'checkout_service.dart';

String _shortRef(String id) {
  final clean = id.replaceAll('ord-', '').replaceAll('sub-', '');
  if (clean.length <= 8) return clean.toUpperCase();
  return clean.substring(0, 8).toUpperCase();
}

/// Shows the confirmation sheet for a placed [CheckoutResult].
void showOrderConfirm(
  BuildContext context, {
  required CheckoutResult result,
  VoidCallback? onTrackOrder,
  VoidCallback? onOpenSubscriptions,
}) {
  showAppSheet<void>(
    context: context,
    expandable: false,
    builder: (_) => _ConfirmSheet(
      result: result,
      onTrackOrder: onTrackOrder,
      onOpenSubscriptions: onOpenSubscriptions,
    ),
  );
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.result,
    this.onTrackOrder,
    this.onOpenSubscriptions,
  });

  final CheckoutResult result;
  final VoidCallback? onTrackOrder;
  final VoidCallback? onOpenSubscriptions;

  void _primary(BuildContext context) {
    Navigator.of(context).pop();
    if (result.isSubscription) {
      onOpenSubscriptions?.call();
    } else {
      onTrackOrder?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = result;
    final id = r.isSubscription ? r.subscriptionId : r.orderId;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPad = viewBottom > 20 ? viewBottom : 20.0;

    final isDark = ShodashaTheme.isDark(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);

    final badge = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: r.attention
            ? ShodashaTheme.warningTintOf(context)
            : ShodashaTheme.blueTintOf(context),
        shape: BoxShape.circle,
      ),
      child: Icon(
        r.attention ? Icons.info_outline_rounded : Icons.check_rounded,
        color: r.attention ? warningInk : accent,
        size: 22,
      ),
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [ShodashaTheme.blueTintDark, ShodashaTheme.surfaceDark]
              : const [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          stops: const [0.0, 0.36],
        ),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 10, 20, bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: ShodashaTheme.borderOf(context),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (reduceMotion)
                  badge
                else
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 260),
                    curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                    builder: (_, t, child) => Opacity(
                      opacity: t,
                      child: Transform.scale(scale: 0.82 + 0.18 * t, child: child),
                    ),
                    child: badge,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    r.isSubscription
                        ? 'Plan created'
                        : r.attention
                        ? 'Order placed · Awaiting payment'
                        : 'Order confirmed',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                      letterSpacing: -0.35,
                      color: ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (r.attention) ...[
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Text(
                  r.attentionMessage,
                  style: TextStyle(fontSize: 12, height: 1.4, color: ink),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: ShodashaTheme.surfaceElevatedOf(context),
                border: Border.all(color: ShodashaTheme.borderOf(context)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: accent,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          r.windowLabel,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (r.waterPaise > 0 || r.depositPaise > 0) ...[
                    Text(
                      'Water ${rupeesLabel(r.waterPaise)}'
                      '${r.depositPaise > 0 ? ' + Deposit ${rupeesLabel(r.depositPaise)}' : ''}'
                      '${r.capsPaise > 0 ? ' + Cap ${rupeesLabel(r.capsPaise)} (at handover)' : ''}',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                  if (r.totalPaise > 0)
                    Text(
                      'Amount: ${rupeesLabel(r.totalPaise)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  if (r.addressLabel.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: muted,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            r.addressLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xs),
                  if (r.isSubscription)
                    Text(
                      'No advance payment today · First delivery billed as usual',
                      style: TextStyle(color: muted, fontSize: 12),
                    )
                  else if (!r.attention)
                    Text(
                      r.payOnDelivery
                          ? 'Pay ${rupeesLabel(r.totalPaise)} in cash when rider arrives'
                          : 'Rider details will appear once assigned',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                ],
              ),
            ),
            if (r.deliveryOtp.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.35),
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: ShodashaTheme.blue,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.key_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Delivery OTP (share with delivery rider)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            r.deliveryOtp,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 4,
                              color: ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (!r.isSubscription) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: ShodashaTheme.bgOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.vpn_key_outlined,
                      size: 16,
                      color: muted,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        'Delivery OTP is visible on your Home & Orders screen.',
                        style: TextStyle(
                          fontSize: 11,
                          color: muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (r.upiPending && !r.attention) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Text(
                  'UPI payment processing — status updates automatically in Orders.',
                  style: TextStyle(fontSize: 12, height: 1.4, color: ink),
                ),
              ),
            ],
            if (r.isSubscription) ...[
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onOpenSubscriptions?.call();
                  },
                  child: const Text('Manage plan in Plans tab'),
                ),
              ),
            ],
            if (!r.attention && r.depositPaise > 0) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: accent,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Refundable safety deposit tracked securely in your Wallet',
                        style: TextStyle(fontSize: 12, height: 1.35, color: ink),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            AppButton(
              label: r.isSubscription ? 'View plans' : 'Track order',
              kind: AppButtonKind.primary,
              skyBlue: true,
              onPressed: () => _primary(context),
            ),
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              label: 'Done',
              kind: AppButtonKind.secondary,
              skyBlue: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
            if (id.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: Text(
                  r.isSubscription
                      ? 'Plan ref #${_shortRef(id)}'
                      : 'Order ref #${_shortRef(id)}',
                  style: TextStyle(
                    color: muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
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
