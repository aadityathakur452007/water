// Order confirmation (server truth, clean mobile receipt).
//
// Shows delivery window, amount, address, and payment instruction.
// Technical raw 36-char UUIDs are hidden from the primary receipt,
// rendered only as a quiet 8-char reference at the bottom.
// Primary action uses canonical AppButton.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/theme.dart';
import '../../shared/ui/app_button.dart';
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
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.44),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 280),
      reverseDuration: Duration(milliseconds: 200),
      curve: Cubic(0.23, 1.0, 0.32, 1.0),
    ),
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

    final badge = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: r.attention
            ? const Color(0xFFFFFBEB)
            : ShodashaTheme.blue.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Icon(
        r.attention ? Icons.info_outline_rounded : Icons.check_rounded,
        color: r.attention ? const Color(0xFFD97706) : ShodashaTheme.blue,
        size: 22,
      ),
    );

    return Container(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          stops: [0.0, 0.36],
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
                  color: const Color(0xFFCBD5E1),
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
                  badge
                      .animate()
                      .fadeIn(duration: const Duration(milliseconds: 220))
                      .scale(
                        begin: const Offset(0.82, 0.82),
                        end: const Offset(1.0, 1.0),
                        duration: const Duration(milliseconds: 260),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                      ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    r.isSubscription
                        ? 'Plan created'
                        : r.attention
                        ? 'Order placed · Awaiting payment'
                        : 'Order confirmed',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                      letterSpacing: -0.35,
                      color: ShodashaTheme.ink,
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
                  color: ShodashaTheme.blueTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Text(
                  r.attentionMessage,
                  style: const TextStyle(fontSize: 12, height: 1.4),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: ShodashaTheme.blue,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          r.windowLabel,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: ShodashaTheme.ink,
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
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                  if (r.totalPaise > 0)
                    Text(
                      'Amount: ${rupeesLabel(r.totalPaise)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: ShodashaTheme.ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  if (r.addressLabel.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: ShodashaTheme.muted,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            r.addressLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xs),
                  if (r.isSubscription)
                    const Text(
                      'No advance payment today · First delivery billed as usual',
                      style: TextStyle(
                        color: ShodashaTheme.muted,
                        fontSize: 12,
                      ),
                    )
                  else if (!r.attention)
                    Text(
                      r.payOnDelivery
                          ? 'Pay ${rupeesLabel(r.totalPaise)} in cash when rider arrives'
                          : 'Rider details will appear once assigned',
                      style: const TextStyle(
                        color: ShodashaTheme.muted,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (r.deliveryOtp.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  border: Border.all(color: const Color(0xFFBAE6FD)),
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
                      child: const Icon(Icons.key_rounded, color: Colors.white, size: 18),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Delivery OTP (share with delivery rider)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            r.deliveryOtp,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 4,
                              color: ShodashaTheme.ink,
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
                  color: ShodashaTheme.bg,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.vpn_key_outlined, size: 16, color: ShodashaTheme.muted),
                    SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        'Delivery OTP is visible on your Home & Orders screen.',
                        style: TextStyle(fontSize: 11, color: ShodashaTheme.muted),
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
                  color: ShodashaTheme.blueTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: const Text(
                  'UPI payment processing — status updates automatically in Orders.',
                  style: TextStyle(fontSize: 12, height: 1.4),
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
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: ShodashaTheme.blue,
                    ),
                    SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Refundable safety deposit tracked securely in your Wallet',
                        style: TextStyle(fontSize: 12, height: 1.35),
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
                  style: const TextStyle(
                    color: ShodashaTheme.muted,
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
