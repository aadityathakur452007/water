// S5 — Rating bottom sheet (once per delivered order + complaint shortcut).
// Contract §4.4 + user-flows flow 6 (≤3 stars offers complaint with order
// pre-attached; 3-day window; photos = v2).
//
// Auto-popup on first delivered view + manual button (ported F4 behavior).
// The complaint shortcut is the nullable S8 door: rendered only when the
// shell wires `onSupport`, so this slice never promises a screen it lacks.
//
// States.md covered: idle, star picked, submitting (spinner), success,
// failure (rate-once copy), already rated.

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
}) {
  return showAppSheet<void>(
    context: context,
    expandable: false,
    builder: (_) =>
        RatingSheet(controller: controller, order: order, onSupport: onSupport),
  );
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
  bool _ratedSuccess = false;

  Future<void> _submit() async {
    if (_stars < 1 || _busy || _ratedSuccess) return;
    setState(() => _busy = true);
    final result = await widget.controller.rate(widget.order.id, _stars);
    if (!mounted) return;
    if (result == RateResult.failed) {
      // Network/401: keep the sheet open so the user can retry instead of
      // being told a rating was already received.
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(ordersStringsHi['rateFailed']!)));
      return;
    }
    if (result == RateResult.success) {
      setState(() {
        _busy = false;
        _ratedSuccess = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(ordersStringsHi['rateAgain']!)));
  }

  void _complaint() {
    // WHY: the S8 support screen owns complaints; this sheet only forwards
    // the intent after closing itself (backend already holds the order).
    final onSupport = widget.onSupport;
    if (onSupport == null) return;
    Navigator.of(context).pop();
    onSupport();
  }

  @override
  Widget build(BuildContext context) {
    final alreadyRated = widget.order.rated;
    return PopScope(
      canPop: !_busy && !_ratedSuccess,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ordersStringsHi['rateTitle']!,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.inkOf(context),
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
                      iconSize: 36,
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
                        scale:
                            !MediaQuery.disableAnimationsOf(context) &&
                                i == _stars
                            ? 1.15
                            : 1.0,
                        duration: const Duration(milliseconds: 180),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                        child: Icon(
                          i <= _stars ? Icons.star : Icons.star_border,
                          color: i <= _stars
                              ? ShodashaTheme.solarDark
                              : ShodashaTheme.mutedOf(context),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                label: ordersStringsHi['rateSubmit']!,
                kind: AppButtonKind.primary,
                busy: _busy,
                success: _ratedSuccess,
                busyLabel: 'Submitting…',
                successLabel: 'Thanks!',
                onPressed:
                    (alreadyRated || _stars < 1 || _busy || _ratedSuccess)
                    ? null
                    : _submit,
              ),
              if (widget.onSupport != null &&
                  ((alreadyRated && (widget.order.stars ?? 0) <= 3) ||
                      (!alreadyRated && _stars > 0 && _stars <= 3))) ...[
                const SizedBox(height: AppSpacing.sm),
                Center(
                  child: TextButton(
                    onPressed: (_busy || _ratedSuccess) ? null : _complaint,
                    style: TextButton.styleFrom(
                      foregroundColor: ShodashaTheme.blueAccentOf(context),
                      minimumSize: const Size(48, ShodashaTheme.minTarget),
                    ),
                    child: Text(ordersStringsHi['complaintShortcut']!),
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
