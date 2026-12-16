// 2-column Water Jar Bento (`FeaturedProductsShowcase`), fed by GET /catalog.
// Uses 60-30-10 color hierarchy (ShodashaTheme.blue accent only, zero mint-teal),
// tabular-nums pricing, bottom-aligned CTAs, staggered scale-in entrance, and
// asymmetric Apple press physics (100ms down / 220ms ease-out release).

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../../shared/ui/app_state_view.dart';
import '../../../shared/ui/status_pill.dart';
import '../../booking/booking_controller.dart';

class FeaturedProductsShowcase extends StatefulWidget {
  const FeaturedProductsShowcase({
    super.key,
    required this.rates,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onOrder,
  });

  final CatalogRates? rates;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final void Function({required int refill, required int container}) onOrder;

  @override
  State<FeaturedProductsShowcase> createState() =>
      _FeaturedProductsShowcaseState();
}

class _FeaturedProductsShowcaseState extends State<FeaturedProductsShowcase>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryCtrl;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..forward();
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: const [
            Expanded(
              child: Text(
                'Order 20L Water',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: ShodashaTheme.ink,
                ),
              ),
            ),
            StatusPill(
              label: 'RO + UV',
              tone: StatusPillTone.info,
              icon: Icons.verified_outlined,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        if (widget.loading && widget.rates == null)
          const _ProductsSkeleton()
        else if (widget.error != null && widget.rates == null)
          AppStateView.error(
            title: 'Prices unavailable',
            message: widget.error,
            onRetry: widget.onRetry,
          )
        else if (widget.rates != null)
          LayoutBuilder(
            builder: (context, constraints) {
              final stackCards = constraints.maxWidth < 310 ||
                  MediaQuery.textScalerOf(context).scale(1) > 1.25;
              final refillCard = _StaggeredEntrance(
                controller: _entryCtrl,
                start: 0.0,
                end: 0.80,
                reduceMotion: reduceMotion,
                child: _JarColumnCard(
                  title: '20L Refill',
                  subtitle: 'Exchange empty jar · RO + UV purified',
                  price: formatInr(widget.rates!.refillPaise),
                  primary: true,
                  onTap: () => widget.onOrder(refill: 1, container: 0),
                ),
              );
              final containerCard = _StaggeredEntrance(
                controller: _entryCtrl,
                start: widget.rates!.supportsRefill ? 0.18 : 0.0,
                end: 1.0,
                reduceMotion: reduceMotion,
                child: _JarColumnCard(
                  title: '20L + New Jar',
                  subtitle: widget.rates!.supportsRefill
                      ? (widget.rates!.depositPaise > 0
                          ? 'Includes ${formatInr(widget.rates!.depositPaise)} deposit · Food-grade'
                          : 'Brand new 20L jar included · Food-grade')
                      : 'Your vendor supplies 20L + New Jar only',
                  price: formatInr(widget.rates!.containerPaise),
                  primary: !widget.rates!.supportsRefill,
                  onTap: () => widget.onOrder(refill: 0, container: 1),
                ),
              );
              if (stackCards) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.rates!.supportsRefill) ...[
                      refillCard,
                      const SizedBox(height: AppSpacing.md),
                    ],
                    containerCard,
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.rates!.supportsRefill) ...[
                      Expanded(child: refillCard),
                      const SizedBox(width: AppSpacing.md),
                    ],
                    Expanded(child: containerCard),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class _StaggeredEntrance extends StatelessWidget {
  const _StaggeredEntrance({
    required this.controller,
    required this.start,
    required this.end,
    required this.reduceMotion,
    required this.child,
  });

  final AnimationController controller;
  final double start;
  final double end;
  final bool reduceMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion) return child;
    final curve = CurvedAnimation(
      parent: controller,
      curve: Interval(start, end, curve: const Cubic(0.23, 1.0, 0.32, 1.0)),
    );
    return FadeTransition(
      opacity: curve,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.95, end: 1.0).animate(curve),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curve),
          child: child,
        ),
      ),
    );
  }
}

class _JarColumnCard extends StatefulWidget {
  const _JarColumnCard({
    required this.title,
    required this.subtitle,
    required this.price,
    required this.primary,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String price;
  final bool primary;
  final VoidCallback onTap;

  @override
  State<_JarColumnCard> createState() => _JarColumnCardState();
}

class _JarColumnCardState extends State<_JarColumnCard> {
  bool _pressed = false;

  static const _pressDown = Duration(milliseconds: 100);
  static const _release = Duration(milliseconds: 220);
  static const _releaseCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : (_pressed ? _pressDown : _release);
    final curve = _pressed ? Curves.easeOut : _releaseCurve;
    final radius = BorderRadius.circular(22);

    return Semantics(
      button: true,
      label: '${widget.title}, ${widget.price}. ${widget.subtitle}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? 0.97 : 1.0,
          duration: duration,
          curve: curve,
          child: AnimatedContainer(
            duration: duration,
            curve: curve,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ShodashaTheme.surface,
              borderRadius: radius,
              border: Border.all(
                color: _pressed || widget.primary
                    ? ShodashaTheme.blue.withValues(alpha: _pressed ? 0.45 : 0.22)
                    : ShodashaTheme.border,
                width: widget.primary ? 1.3 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(
                    alpha: widget.primary ? 0.08 : 0.04,
                  ),
                  blurRadius: _pressed ? 8 : 16,
                  offset: Offset(0, _pressed ? 2 : 6),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Clean centered sky-tinted jar image frame with subtle press ripple
                AnimatedContainer(
                  duration: duration,
                  curve: curve,
                  height: 124,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: _pressed
                          ? const [Color(0xFFE0F2FE), Color(0xFFBAE6FD)]
                          : const [Color(0xFFF0F9FF), Color(0xFFE0F2FE)],
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Center(
                    child: AnimatedScale(
                      scale: _pressed && !reduceMotion ? 1.06 : 1.0,
                      duration: duration,
                      curve: curve,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/20l.jpg',
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.water_drop_rounded,
                            color: ShodashaTheme.blue,
                            size: 40,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ShodashaTheme.ink,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.muted,
                    height: 1.32,
                  ),
                ),
                const Spacer(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.price,
                          style: const TextStyle(
                            fontSize: 19.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: ShodashaTheme.ink,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedScale(
                      scale: _pressed && !reduceMotion ? 0.94 : 1.0,
                      duration: duration,
                      curve: curve,
                      child: AnimatedContainer(
                        duration: duration,
                        curve: curve,
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: _pressed
                                ? const [Color(0xFF0369A1), Color(0xFF075985)]
                                : const [Color(0xFF0EA5E9), Color(0xFF0284C7)],
                          ),
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: [
                            BoxShadow(
                              color: ShodashaTheme.blue.withValues(
                                alpha: _pressed ? 0.14 : 0.28,
                              ),
                              blurRadius: _pressed ? 4 : 10,
                              offset: Offset(0, _pressed ? 1 : 3),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Order',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductsSkeleton extends StatelessWidget {
  const _ProductsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 224,
            decoration: BoxDecoration(
              color: ShodashaTheme.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: ShodashaTheme.border),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Container(
            height: 224,
            decoration: BoxDecoration(
              color: ShodashaTheme.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: ShodashaTheme.border),
            ),
          ),
        ),
      ],
    );
  }
}
