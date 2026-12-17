// S5 — Rating bottom sheet (once per delivered order + complaint shortcut).
// Contract §4.4 + user-flows flow 6 (≤3 stars offers complaint with order
// pre-attached; 3-day window; photos = v2).

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'orders_controller.dart';

/// Shows the rating sheet for [order] (auto or manual entry point).
Future<void> showRatingSheet(
  BuildContext context,
  OrdersController controller,
  Order order, {
  VoidCallback? onSupport,
}) async {
  final msg = await showAppSheet<String>(
    context: context,
    expandable: false,
    builder: (_) =>
        RatingSheet(controller: controller, order: order, onSupport: onSupport),
  );
  if (msg != null && context.mounted) {
    showAppToast(context, msg, tone: AppToastTone.success);
  }
}

/// 1–5 star sheet; submit disabled until a star is picked or already rated.
class RatingSheet extends StatefulWidget {
  const RatingSheet({
    super.key,
    required this.controller,
    required this.order,
    this.onSupport,
  });

  final OrdersController controller;
  final Order order;
  final VoidCallback? onSupport;

  @override
  State<RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<RatingSheet> {
  int _stars = 0;
  bool _busy = false;

  Future<void> _submit() async {
    if (_stars < 1 || _busy) return;
    setState(() => _busy = true);
    final result = await widget.controller.rate(widget.order.id, _stars);
    if (!mounted) return;
    if (result == RateResult.failed) {
      setState(() => _busy = false);
      showAppToast(
        context,
        ordersStringsHi['rateFailed']!,
        tone: AppToastTone.error,
      );
      return;
    }
    Navigator.of(context).pop(
      result == RateResult.success
          ? ordersStringsHi['rateThanks']!
          : ordersStringsHi['rateAgain']!,
    );
  }

  void _complaint() {
    final onSupport = widget.onSupport;
    if (onSupport == null) return;
    Navigator.of(context).pop();
    onSupport();
  }

  @override
  Widget build(BuildContext context) {
    final alreadyRated = widget.order.rated;
    final showComplaint = widget.onSupport != null &&
        ((alreadyRated && (widget.order.stars ?? 0) <= 3) ||
            (!alreadyRated && _stars > 0 && _stars <= 3));
    return AppSheet(
      showHandle: true,
      footer: AppButton(
        label: ordersStringsHi['rateSubmit']!,
        kind: AppButtonKind.primary,
        busy: _busy,
        onPressed: (alreadyRated || _stars < 1 || _busy) ? null : _submit,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            ordersStringsHi['rateTitle']!,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.ink,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 4,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  iconSize: 34,
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: '$i / 5',
                  onPressed: alreadyRated
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _stars = i);
                        },
                  icon: AnimatedScale(
                    scale: !MediaQuery.disableAnimationsOf(context) &&
                            i == _stars
                        ? 1.12
                        : 1.0,
                    duration: AppMotion.responsive(context, AppMotion.fast),
                    curve: AppMotion.spring,
                    child: AppIcon(
                      AppIcons.star,
                      size: 32,
                      color: i <= _stars
                          ? ShodashaTheme.solarDark
                          : ShodashaTheme.muted,
                    ),
                  ),
                ),
            ],
          ),
          AppReveal(
            visible: showComplaint,
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Center(
                child: TextButton(
                  onPressed: _complaint,
                  style: TextButton.styleFrom(
                    foregroundColor: ShodashaTheme.blue,
                    minimumSize: const Size(48, ShodashaTheme.minTarget),
                  ),
                  child: Text(ordersStringsHi['complaintShortcut']!),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
