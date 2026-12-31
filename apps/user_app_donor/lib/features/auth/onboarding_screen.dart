// First-launch 3-step onboarding stepper (Guest Mode vs Sign In fork).
//
// Shown once on cold install before entering Guest Mode or Sign In/Create
// Account. Supports swipe navigation, Skip affordance (>=48dp), step-by-step
// Android Predictive Back (PopScope), dynamic/live catalog deposit truth,
// and full reduced-motion + large-text accessibility.

import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../booking/booking_controller.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onExploreGuest,
    required this.onSignIn,
    this.catalogRates,
    this.canPopRoot = true,
  });

  final VoidCallback onExploreGuest;
  final VoidCallback onSignIn;
  final CatalogRates? catalogRates;
  final bool canPopRoot;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageCtrl = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _goToPage(int target) {
    final clamped = target.clamp(0, 2);
    if (clamped == _page) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _pageCtrl.jumpToPage(clamped);
    } else {
      _pageCtrl.animateToPage(
        clamped,
        duration: AppMotion.slow,
        curve: AppMotion.easeOut,
      );
    }
  }

  void _nextPage() {
    if (_page < 2) {
      _goToPage(_page + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final bgColor = ShodashaTheme.bgOf(context);
    final isDark = ShodashaTheme.isDark(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final heroHeight = (screenHeight * 0.44).clamp(248.0, 396.0);
    final topInset = MediaQuery.paddingOf(context).top;

    final depositPaise = widget.catalogRates?.depositPaise ?? 0;
    final depositHeadline = depositPaise > 0
        ? 'Flexible plans, ${formatInr(depositPaise)} deposit'
        : 'Flexible plans, ₹0 upfront deposit';
    final depositBody = depositPaise > 0
        ? 'Schedule daily or alternate-day water delivery and pause anytime. '
            'Pay a transparent ${formatInr(depositPaise)} refundable deposit per jar held.'
        : 'Schedule daily or alternate-day water delivery and pause or resume anytime. '
            'Pay ₹0 upfront jar deposit — only ₹650 if a jar is damaged or lost.';

    final steps = [
      _StepSpec(
        title: 'Pure 20L water, every morning',
        body:
            'Sealed RO + UV drinking water delivered right to your doorstep between 7 AM and 12 PM — no phone calls or chasing vendors.',
        visual: _StepOneHeroVisual(
          height: heroHeight,
          bgColor: bgColor,
          isDark: isDark,
        ),
      ),
      _StepSpec(
        title: depositHeadline,
        body: depositBody,
        visual: _StepTwoPlansVisual(
          height: heroHeight,
          depositPaise: depositPaise,
        ),
      ),
      _StepSpec(
        title: 'Live rider tracking & doorstep OTP',
        body:
            'Follow your delivery partner on the live route map and confirm every jar handover with a 4-digit OTP.',
        visual: _StepThreeTrackingVisual(height: heroHeight),
      ),
    ];

    return PopScope(
      canPop: _page == 0 && widget.canPopRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_page > 0) {
          _goToPage(_page - 1);
        }
      },
      child: Scaffold(
        backgroundColor: bgColor,
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: PageView.builder(
                    controller: _pageCtrl,
                    itemCount: steps.length,
                    onPageChanged: (idx) => setState(() => _page = idx),
                    itemBuilder: (context, idx) {
                      final step = steps[idx];
                      return SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            step.visual,
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: kMaxContentWidth,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    AppGrid.page,
                                    AppGrid.x1,
                                    AppGrid.page,
                                    AppGrid.x2,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        step.title,
                                        style: ShodashaType.titleOf(context)
                                            .copyWith(
                                              fontSize: 24,
                                              height: 1.18,
                                            ),
                                      ),
                                      const SizedBox(height: AppGrid.mid),
                                      Text(
                                        step.body,
                                        style: ShodashaType.bodyOf(context)
                                            .copyWith(
                                              fontSize: 15,
                                              height: 1.48,
                                              color:
                                                  ShodashaTheme.inkSecondaryOf(
                                                    context,
                                                  ),
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: kMaxContentWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppGrid.page,
                          AppGrid.x1,
                          AppGrid.page,
                          AppGrid.x2,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _StepDots(
                              count: steps.length,
                              current: _page,
                              reduceMotion: reduceMotion,
                            ),
                            const SizedBox(height: AppGrid.x2),
                            AnimatedSwitcher(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : AppMotion.normal,
                              switchInCurve: AppMotion.easeOut,
                              switchOutCurve: Curves.easeOut,
                              child: _page < 2
                                  ? KeyedSubtree(
                                      key: const ValueKey('onboard-next'),
                                      child: AppGradientButton(
                                        label: 'Next',
                                        icon: Icons.arrow_forward_rounded,
                                        onTap: _nextPage,
                                      ),
                                    )
                                  : KeyedSubtree(
                                      key: const ValueKey('onboard-fork'),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          AppGradientButton(
                                            label: 'Explore App First (Guest)',
                                            icon: Icons.explore_outlined,
                                            onTap: widget.onExploreGuest,
                                          ),
                                          const SizedBox(height: AppGrid.mid),
                                          AppButton(
                                            label: 'Sign In / Create Account',
                                            kind: AppButtonKind.secondary,
                                            onPressed: widget.onSignIn,
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_page < 2)
              Positioned(
                top: topInset + AppGrid.x1,
                right: AppGrid.page,
                child: Semantics(
                  button: true,
                  label: 'Skip onboarding',
                  child: Material(
                    color: isDark
                        ? ShodashaTheme.surfaceElevatedDark.withValues(
                            alpha: 0.92,
                          )
                        : Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: widget.onExploreGuest,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 64,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppGrid.x2,
                            vertical: AppGrid.mid,
                          ),
                          child: Center(
                            child: Text(
                              'Skip',
                              style: ShodashaType.bodyBoldOf(context).copyWith(
                                fontSize: 13.5,
                                color: ShodashaTheme.blueAccentOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StepSpec {
  const _StepSpec({
    required this.title,
    required this.body,
    required this.visual,
  });

  final String title;
  final String body;
  final Widget visual;
}

class _StepDots extends StatelessWidget {
  const _StepDots({
    required this.count,
    required this.current,
    required this.reduceMotion,
  });

  final int count;
  final int current;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    final inactive = ShodashaTheme.borderOf(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(count, (i) {
        final active = i == current;
        return AnimatedContainer(
          duration: reduceMotion ? Duration.zero : AppMotion.normal,
          curve: AppMotion.easeOut,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: active ? 24 : 8,
          height: 8,
          decoration: BoxDecoration(
            color: active ? accent : inactive,
            borderRadius: BorderRadius.circular(999),
          ),
        );
      }),
    );
  }
}

class _StepOneHeroVisual extends StatelessWidget {
  const _StepOneHeroVisual({
    required this.height,
    required this.bgColor,
    required this.isDark,
  });

  final double height;
  final Color bgColor;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/delivery_hero.webp',
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.15),
          ),
          if (isDark)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x4D081629), Color(0x00081629)],
                  stops: [0.0, 0.35],
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: height * 0.34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bgColor.withValues(alpha: 0.0),
                    bgColor.withValues(alpha: 0.72),
                    bgColor,
                  ],
                  stops: const [0.0, 0.62, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepTwoPlansVisual extends StatelessWidget {
  const _StepTwoPlansVisual({
    required this.height,
    required this.depositPaise,
  });

  final double height;
  final int depositPaise;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    final isDark = ShodashaTheme.isDark(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        children: [
          AmbientWaterCanvas(height: height),
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppGrid.page,
                    AppGrid.x4,
                    AppGrid.page,
                    AppGrid.x2,
                  ),
                  child: LayeredGlassSurface(
                    accentGlow: true,
                    padding: const EdgeInsets.all(AppGrid.x2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.calendar_month_rounded,
                              size: 20,
                              color: accent,
                            ),
                            const SizedBox(width: AppGrid.x1),
                            Expanded(
                              child: Text(
                                'Morning Plan',
                                style: ShodashaType.bodyBoldOf(context),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: ShodashaTheme.successTintOf(context),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Pause anytime',
                                style: ShodashaType.micro.copyWith(
                                  color: ShodashaTheme.successInkOf(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppGrid.mid),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: ShodashaTheme.blue,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  'Daily',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppGrid.x1),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? ShodashaTheme.surfaceElevatedDark
                                      : ShodashaTheme.softBlueTintOf(context),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: ShodashaTheme.borderOf(context),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'Alternate days',
                                  style: ShodashaType.microOf(context).copyWith(
                                    color: ShodashaTheme.inkOf(context),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppGrid.mid),
                        Row(
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              size: 16,
                              color: accent,
                            ),
                            const SizedBox(width: AppGrid.x1),
                            Expanded(
                              child: Text(
                                depositPaise > 0
                                    ? '${formatInr(depositPaise)} refundable deposit per jar held'
                                    : '₹0 upfront jar deposit · ₹650 only if damaged/lost',
                                style: ShodashaType.microOf(context),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepThreeTrackingVisual extends StatelessWidget {
  const _StepThreeTrackingVisual({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    final isDark = ShodashaTheme.isDark(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        children: [
          AmbientWaterCanvas(height: height),
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppGrid.page,
                    AppGrid.x3,
                    AppGrid.page,
                    AppGrid.x2,
                  ),
                  child: LayeredGlassSurface(
                    accentGlow: true,
                    padding: const EdgeInsets.all(AppGrid.x2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: const BoxDecoration(
                                color: ShodashaTheme.blue,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.local_shipping_rounded,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: AppGrid.mid),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Out for delivery',
                                    style: ShodashaType.bodyBoldOf(context),
                                  ),
                                  Text(
                                    'Live map route · Morning 7 AM – 12 PM',
                                    style: ShodashaType.microOf(context),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppGrid.x2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppGrid.mid,
                            vertical: AppGrid.mid,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? ShodashaTheme.surfaceElevatedDark
                                : ShodashaTheme.softBlueTintOf(context),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: ShodashaTheme.borderOf(context),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.pin_rounded, size: 18, color: accent),
                              const SizedBox(width: AppGrid.x1),
                              Expanded(
                                child: Text(
                                  'Doorstep handover OTP',
                                  style: ShodashaType.microOf(context).copyWith(
                                    color: ShodashaTheme.inkOf(context),
                                  ),
                                ),
                              ),
                              Text(
                                '4 8 2 9',
                                style: ShodashaType.titleOf(context).copyWith(
                                  color: accent,
                                  letterSpacing: 3,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
