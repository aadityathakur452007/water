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
  final void Function({required int container}) onOrder;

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
          children: [
            Expanded(
              child: Text(
                'Order 20L Water',
                style: ShodashaType.titleOf(context),
              ),
            ),
            const StatusPill(
              label: 'RO + UV',
              tone: StatusPillTone.info,
              icon: Icons.verified_outlined,
            ),
          ],
        ),
        const SizedBox(height: AppGrid.x2),
        if (widget.loading && widget.rates == null)
          const _ProductsSkeleton()
        else if (widget.error != null && widget.rates == null)
          AppStateView.error(
            title: 'Prices unavailable',
            message: widget.error,
            onRetry: widget.onRetry,
          )
        else if (widget.rates != null)
          _StaggeredEntrance(
            controller: _entryCtrl,
            start: 0.0,
            end: 0.9,
            reduceMotion: reduceMotion,
            child: _JarColumnCard(
              title: widget.rates!.containerTitle,
              subtitle:
                  (widget.rates!.containerSubtitle != null &&
                      widget.rates!.containerSubtitle!.isNotEmpty)
                  ? widget.rates!.containerSubtitle!
                  : (widget.rates!.depositPaise > 0
                        ? 'Pure RO + UV water · ${formatInr(widget.rates!.depositPaise)} deposit on new jar'
                        : 'Pure RO + UV water · Food-grade 20L container'),
              offerBadge: widget.rates!.offerBadge,
              price: formatInr(widget.rates!.containerPaise),
              primary: true,
              onTap: () => widget.onOrder(container: 1),
            ),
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
    this.offerBadge = '',
    required this.price,
    required this.primary,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String offerBadge;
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

    final isDark = ShodashaTheme.isDark(context);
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
            padding: const EdgeInsets.all(AppGrid.x2),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [
                        ShodashaTheme.surfaceElevatedDark,
                        ShodashaTheme.surfaceDark,
                      ]
                    : const [
                        Color(0xFFFFFFFF),
                        Color(0xFFF3F9FF),
                      ],
              ),
              borderRadius: BorderRadius.circular(AppGrid.rCard),
              border: Border.all(
                color: _pressed
                    ? ShodashaTheme.blueAccentOf(context).withValues(alpha: 0.55)
                    : (isDark
                          ? ShodashaTheme.borderDark
                          : const Color(0xFFDBEAFE)),
                width: 1.0,
              ),
              boxShadow: isDark
                  ? null
                  : (_pressed
                        ? ShodashaTheme.subtleCardShadow
                        : ShodashaTheme.ambientGlassShadow),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: curve,
                  height: 128,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: ShodashaTheme.isDark(context)
                          ? (_pressed
                              ? const [Color(0xFF132A45), Color(0xFF1B3A5E)]
                              : const [Color(0xFF0F2238), Color(0xFF16304E)])
                          : (_pressed
                              ? const [Color(0xFFE0F2FE), Color(0xFFBAE6FD)]
                              : const [Color(0xFFF0F9FF), Color(0xFFE0F2FE)]),
                    ),
                    borderRadius: BorderRadius.circular(AppGrid.rInner),
                  ),
                  padding: const EdgeInsets.all(AppGrid.x2),
                  child: Center(
                    child: AnimatedScale(
                      scale: _pressed && !reduceMotion ? 1.06 : 1.0,
                      duration: duration,
                      curve: curve,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppGrid.rInner),
                        child: Image.asset(
                          'assets/20l.jpg',
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.water_drop_rounded,
                            color: ShodashaTheme.blueAccentOf(context),
                            size: 40,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppGrid.x2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ShodashaType.titleOf(context),
                      ),
                    ),
                    if (widget.offerBadge.isNotEmpty) ...[
                      const SizedBox(width: AppGrid.x2),
                      StatusPill(
                        label: widget.offerBadge,
                        tone: StatusPillTone.brand,
                        icon: Icons.local_offer_rounded,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppGrid.iconGap),
                Text(
                  widget.subtitle,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: ShodashaType.microOf(context),
                ),
                const SizedBox(height: AppGrid.x2),
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.price,
                          style: ShodashaType.titleOf(context).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppGrid.x1),
                    AnimatedScale(
                      scale: _pressed && !reduceMotion ? 0.94 : 1.0,
                      duration: duration,
                      curve: curve,
                      child: AnimatedContainer(
                        duration: duration,
                        curve: curve,
                        constraints: const BoxConstraints(minHeight: 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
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
    return Container(
      height: 224,
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppGrid.rCard),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
    );
  }
}
