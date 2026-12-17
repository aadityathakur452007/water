// Order confirmation (server truth, compact 2-chip mobile receipt).
//
// Shows delivery OTP + arrival window chips, amount, address, and payment note.
// Technical 36-char UUIDs are hidden behind a quiet 8-char reference.

import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'booking_controller.dart';
import 'checkout_service.dart';

String _shortRef(String id) {
  final clean = id.replaceAll('ord-', '').replaceAll('sub-', '');
  if (clean.length <= 8) return clean.toUpperCase();
  return clean.substring(0, 8).toUpperCase();
}

/// Shows the standalone confirmation sheet for a placed [CheckoutResult].
void showOrderConfirm(
  BuildContext context, {
  required CheckoutResult result,
  VoidCallback? onTrackOrder,
  VoidCallback? onOpenSubscriptions,
}) {
  showAppSheet<void>(
    context: context,
    expandable: false,
    builder: (sheetCtx) => AppSheet(
      showHandle: true,
      footer: OrderReceiptActions(
        result: result,
        onPrimary: () {
          Navigator.of(sheetCtx).pop();
          if (result.isSubscription) {
            onOpenSubscriptions?.call();
          } else {
            onTrackOrder?.call();
          }
        },
        onDone: () => Navigator.of(sheetCtx).pop(),
      ),
      child: OrderConfirmedReceipt(result: result),
    ),
  );
}

/// Primary + secondary action pair shared by inline checkout receipt and
/// standalone [showOrderConfirm].
class OrderReceiptActions extends StatelessWidget {
  const OrderReceiptActions({
    super.key,
    required this.result,
    required this.onPrimary,
    required this.onDone,
  });

  final CheckoutResult result;
  final VoidCallback onPrimary;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppButton(
          label: result.isSubscription ? 'View plans' : 'Track order',
          kind: AppButtonKind.primary,
          onPressed: onPrimary,
        ),
        const SizedBox(height: AppSpacing.xs),
        AppButton(
          label: 'Done',
          kind: AppButtonKind.secondary,
          onPressed: onDone,
        ),
      ],
    );
  }
}

/// Compact Paper-Ink confirmation body with 1 Dew affirmation bead and 2 key chips.
class OrderConfirmedReceipt extends StatelessWidget {
  const OrderConfirmedReceipt({super.key, required this.result});

  final CheckoutResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final id = r.isSubscription ? r.subscriptionId : r.orderId;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    Widget badge = DewBeadSurface(
      tone: r.attention ? AppGlassTone.white : AppGlassTone.green,
      shape: BoxShape.circle,
      padding: const EdgeInsets.all(10),
      child: AppIcon(
        r.attention ? AppIcons.info : AppIcons.check,
        color: r.attention ? InkHues.amber : Colors.white,
        size: 20,
      ),
    );
    if (!reduceMotion) {
      badge = TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.86, end: 1.0),
        duration: AppMotion.reveal,
        curve: AppMotion.spring,
        builder: (context, scale, child) => Transform.scale(
          scale: scale,
          child: child,
        ),
        child: badge,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            badge,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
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
                  if (id.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      r.isSubscription
                          ? 'Plan ref #${_shortRef(id)}'
                          : 'Order ref #${_shortRef(id)}',
                      style: const TextStyle(
                        color: ShodashaTheme.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        if (r.attention && r.attentionMessage.isNotEmpty) ...[
          InkSurface(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppIcon(AppIcons.warning, size: 17, color: InkHues.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    r.attentionMessage,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        // 2-chip receipt grid: Delivery OTP (when present) + Arrival window
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (r.deliveryOtp.isNotEmpty)
              _ReceiptChip(
                icon: AppIcons.lock,
                iconColor: InkHues.blue,
                label: 'Delivery OTP',
                value: r.deliveryOtp,
                emphasized: true,
              ),
            _ReceiptChip(
              icon: AppIcons.clock,
              iconColor: InkHues.cyan,
              label: 'Arrival window',
              value: r.windowLabel,
            ),
            if (r.totalPaise > 0)
              _ReceiptChip(
                icon: AppIcons.rupee,
                iconColor: InkHues.green,
                label: r.payOnDelivery ? 'Cash on delivery' : 'Amount',
                value: rupeesLabel(r.totalPaise),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        InkSurface(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (r.waterPaise > 0 || r.depositPaise > 0)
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
              if (r.addressLabel.isNotEmpty) ...[
                if (r.waterPaise > 0 || r.depositPaise > 0)
                  const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppIcon(
                      AppIcons.mapPin,
                      size: 15,
                      color: InkHues.blue,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        r.addressLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              if (r.isSubscription)
                const Text(
                  'No advance charge today · First delivery billed as usual',
                  style: TextStyle(color: ShodashaTheme.muted, fontSize: 12),
                )
              else if (!r.attention)
                Text(
                  r.payOnDelivery
                      ? 'Pay ${rupeesLabel(r.totalPaise)} cash when your partner arrives'
                      : 'Partner details will appear once assigned',
                  style: const TextStyle(
                    color: ShodashaTheme.muted,
                    fontSize: 12,
                  ),
                ),
              if (r.deliveryOtp.isEmpty && !r.isSubscription) ...[
                const SizedBox(height: 4),
                const Text(
                  'Delivery OTP is shown on Home and Orders',
                  style: TextStyle(color: ShodashaTheme.muted, fontSize: 11.5),
                ),
              ],
              if (!r.attention && r.depositPaise > 0) ...[
                const SizedBox(height: 4),
                const Text(
                  'Refundable deposit tracked in Wallet',
                  style: TextStyle(color: ShodashaTheme.muted, fontSize: 11.5),
                ),
              ],
              if (r.upiPending && !r.attention) ...[
                const SizedBox(height: 4),
                const Text(
                  'UPI status updates automatically in Orders',
                  style: TextStyle(color: ShodashaTheme.muted, fontSize: 11.5),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ReceiptChip extends StatelessWidget {
  const _ReceiptChip({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return InkSurface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 16, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.muted,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: emphasized ? 17 : 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: emphasized ? 2.5 : 0,
                    color: ShodashaTheme.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
