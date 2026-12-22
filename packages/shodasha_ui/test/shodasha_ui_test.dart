import 'package:flutter_test/flutter_test.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

Widget _wrapHost(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: buildShodashaTheme(),
    builder: (context, inner) {
      final base = inner ?? const SizedBox.shrink();
      final wrapped = MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: ShodashaGlassHost(child: base),
      );
      return wrapped;
    },
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('LiquidGlassNavBar renders tabs and scrubs/taps smoothly', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      _wrapHost(
        StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.bottomCenter,
            child: LiquidGlassNavBar(
              selectedIndex: selected,
              onDestinationSelected: (i) => setState(() => selected = i),
              items: const [
                LiquidNavItem(
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  label: 'Home',
                ),
                LiquidNavItem(
                  icon: Icons.receipt_long_outlined,
                  selectedIcon: Icons.receipt_long_rounded,
                  label: 'Orders',
                  badgeCount: 2,
                ),
                LiquidNavItem(
                  icon: Icons.person_outline_rounded,
                  selectedIcon: Icons.person_rounded,
                  label: 'Profile',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Orders'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    // Odometer badge: digit lives in the strip, assert via AppBadge count.
    expect(tester.widget<AppBadge>(find.byType(AppBadge)).count, 2);

    final navGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(LiquidGlassNavBar),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(navGlass.labelled, isFalse);
    expect(navGlass.borderRadius, BorderRadius.zero);
    expect(navGlass.finish?.tint.a, 0.0);
    expect(navGlass.ripple, kShodashaWaterRipple);
    expect(find.byType(GlassTravel), findsNothing);
    expect(find.byType(GlassBar), findsNothing);

    await tester.tap(find.text('Profile'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(selected, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DewFlow animates digit changes and respects disableAnimations', (
    tester,
  ) async {
    var val = 999;
    await tester.pumpWidget(
      _wrapHost(
        StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              DewFlow(value: val, format: (v) => '₹$v'),
              ElevatedButton(
                onPressed: () => setState(() => val = 1036),
                child: const Text('Bump'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('₹999'), findsOneWidget);

    await tester.tap(find.text('Bump'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('₹1036'), findsOneWidget);

    // Reduced-motion path renders a plain Text immediately.
    await tester.pumpWidget(
      _wrapHost(
        const DewFlow(value: 42, format: null),
        reduceMotion: true,
      ),
    );
    expect(find.text('42'), findsOneWidget);
  });

  testWidgets('DewFlow odometer keeps slot width across single-digit rolls', (
    tester,
  ) async {
    const style = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);
    Future<double> widthFor(int v) async {
      await tester.pumpWidget(_wrapHost(DewFlow(value: v, style: style)));
      await tester.pumpAndSettle();
      return tester.getSize(find.byType(DewFlow)).width;
    }

    final w9 = await widthFor(9);
    // Mid-roll 9 -> 0 must not change layout width (no AnimatedSize fire).
    await tester.pumpWidget(_wrapHost(const DewFlow(value: 0, style: style)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(DewFlow)).width, w9);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('0'), findsOneWidget);
    expect(tester.getSize(find.byType(DewFlow)).width, w9);

    // Digit-count growth widens once (insertion), then stays stable.
    final w10 = await widthFor(10);
    expect(w10, greaterThan(w9));
    expect(await widthFor(11), w10);
    expect(await widthFor(19), w10);

    // Rapid reversal mid-roll retargets and settles on the final digit.
    await widthFor(1);
    await tester.pumpWidget(_wrapHost(const DewFlow(value: 2, style: style)));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpWidget(_wrapHost(const DewFlow(value: 1, style: style)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Regrouping insertion: 999 -> 1,000 keeps places, lands on final label.
    await tester.pumpWidget(
      _wrapHost(
        DewFlow(value: 1000, format: (v) => '₹1,000', style: style),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('₹1,000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DewPipeline shows all stage labels and completion state', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapHost(
        const DewPipeline(
          at: 3,
          working: true,
          stages: [
            DewStage(id: '1', label: 'Confirmed', icon: Icons.check),
            DewStage(id: '2', label: 'Packed', icon: Icons.inventory_2),
            DewStage(id: '3', label: 'On the way', icon: Icons.local_shipping),
            DewStage(id: '4', label: 'Delivered', icon: Icons.water_drop),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Packed'), findsOneWidget);
    expect(find.text('On the way'), findsOneWidget);
    expect(find.text('Delivered'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showAppToast renders Dew pill above bottom bar and dismisses', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapHost(
        Builder(
          builder: (ctx) => Center(
            child: AppGradientButton(
              label: 'Deliver',
              tone: AppGlassTone.green,
              onTap: () => showAppToast(
                ctx,
                'Jar delivered safely',
                tone: AppToastTone.success,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Deliver'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Jar delivered safely'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Jar delivered safely'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showAppSheet and showAppDialog work cleanly under ShodashaGlassHost', (
    tester,
  ) async {
    bool? confirmed;
    await tester.pumpWidget(
      _wrapHost(
        Builder(
          builder: (ctx) => Column(
            children: [
              BubbleIconGroup(
                actions: [
                  BubbleIconAction(
                    icon: Icons.info_outline,
                    tooltip: 'Open dialog',
                    onPressed: () async {
                      confirmed = await showConfirmSheet(
                        context: ctx,
                        title: 'Cancel order?',
                        message: 'Your refund starts immediately.',
                        confirmLabel: 'Yes, cancel',
                        destructive: true,
                      );
                    },
                  ),
                  BubbleIconAction(
                    icon: Icons.open_in_new,
                    tooltip: 'Open sheet',
                    onPressed: () {
                      showAppSheet<void>(
                        context: ctx,
                        builder: (sCtx) => AppSheet(
                          title: 'Pickup details',
                          onClose: () => Navigator.of(sCtx).pop(),
                          child: const Text('20L empty jar ready'),
                        ),
                      );
                    },
                  ),
                ],
              ),
              AppSwitch(value: true, onChanged: (_) {}),
              AppStepper(value: 2, onChanged: (_) {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    // BubbleIconGroup now uses a shared GlassSurface with water-repel ripple.
    final groupGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(BubbleIconGroup),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(groupGlass.ripple, kShodashaButtonRipple);
    expect(find.byType(GlassButton), findsNothing);
    expect(find.byType(GlassSwitch), findsNothing);
    expect(find.byType(GlassStepper), findsNothing);

    expect(find.text('Open dialog'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Open dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Cancel order?'), findsOneWidget);

    await tester.tap(find.text('Yes, cancel'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);

    await tester.tap(find.bySemanticsLabel('Open sheet'));
    await tester.pumpAndSettle();
    expect(find.text('Pickup details'), findsOneWidget);
    expect(find.text('20L empty jar ready'), findsOneWidget);
    Navigator.of(tester.element(find.text('Pickup details'))).pop();
    await tester.pumpAndSettle();

    // Even a bare child inside showAppSheet gets an opaque white (#FFFFFF) sheet.
    showAppSheet<void>(
      context: tester.element(find.byType(AppStepper)),
      builder: (_) => const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Bare white sheet'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bare white sheet'), findsOneWidget);
    final bs = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(bs.backgroundColor, ShodashaTheme.surface);
    expect(bs.backgroundColor?.a, 1.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AppStepContainer, AppReveal, InkSegmentedBar, and AppToast retargeting', (
    tester,
  ) async {
    var step = 1;
    var showDetail = false;
    var filter = 'all';
    var switched = false;
    var disposed = false;

    await tester.pumpWidget(
      _wrapHost(
        StatefulBuilder(
          builder: (ctx, setState) => Column(
            children: [
              InkSegmentedBar<String>(
                selected: filter,
                onSelected: (v) => setState(() => filter = v),
                options: const [
                  InkSegmentOption(value: 'all', label: 'All', count: 5),
                  InkSegmentOption(value: 'due', label: 'Unpaid', count: 2),
                ],
              ),
              AppSwitch(
                value: switched,
                semanticLabel: 'Duty',
                onChanged: (v) => setState(() => switched = v),
              ),
              AppStepContainer(
                stepKey: step,
                child: step == 1
                    ? const SizedBox(height: 40, child: Text('Step One'))
                    : const SizedBox(height: 120, child: Text('Step Two')),
              ),
              AppReveal(
                visible: showDetail,
                child: const Text('Conditional Field'),
              ),
              AppButton(
                label: 'Next',
                onPressed: () {
                  setState(() {
                    step = step == 1 ? 2 : 1;
                    showDetail = !showDetail;
                  });
                  showAppToast(ctx, 'First toast');
                  showAppToast(ctx, 'Updated toast', tone: AppToastTone.success);
                },
              ),
              AppButton(
                label: 'Open Scoped Sheet',
                kind: AppButtonKind.secondary,
                onPressed: () {
                  showAppSheet<void>(
                    context: ctx,
                    builder: (sCtx) => AppSheetDisposeScope(
                      onDispose: () => disposed = true,
                      child: AppSheet(
                        title: 'Scoped',
                        onClose: () => Navigator.of(sCtx).pop(),
                        child: const Text('Body'),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Unpaid'));
    await tester.pumpAndSettle();
    expect(filter, 'due');

    await tester.tap(find.bySemanticsLabel('Duty'));
    await tester.pumpAndSettle();
    expect(switched, isTrue);

    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Step Two'), findsOneWidget);
    expect(find.text('Conditional Field'), findsOneWidget);
    expect(find.text('First toast'), findsNothing);
    expect(find.text('Updated toast'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Updated toast'), findsNothing);

    await tester.tap(find.text('Open Scoped Sheet'));
    await tester.pumpAndSettle();
    expect(disposed, isFalse);
    Navigator.of(tester.element(find.text('Scoped'))).pop();
    await tester.pumpAndSettle();
    expect(disposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SkyWater gradient, Liquid Glass buttons, Lucide gradient icons, and AppBanner render cleanly', (
    tester,
  ) async {
    var retried = 0;
    await tester.pumpWidget(
      _wrapHost(
        SkyWaterScaffoldBody(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              AppGradientButton(label: 'Continue', onTap: () {}),
              const SizedBox(height: 12),
              AppButton(
                label: 'Secondary action',
                kind: AppButtonKind.secondary,
                icon: AppIcons.sync,
                onPressed: () {},
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const LiquidGlassIcon(icon: AppIcons.droplet),
                  const SizedBox(width: 8),
                  BubbleIconButton(
                    icon: AppIcons.bell,
                    tooltip: 'Alerts',
                    onPressed: () {},
                  ),
                  const SizedBox(width: 8),
                  AppIconButton(
                    icon: AppIcons.mapPin,
                    tooltip: 'Pin',
                    onPressed: () {},
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppBanner.offline(onRetry: () => retried++),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SkyWaterBackdrop), findsOneWidget);
    expect(find.byType(ShaderMask), findsWidgets);

    final gradGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(AppGradientButton),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(gradGlass.ripple, kShodashaButtonRipple);

    final secGlass = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(AppButton),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(secGlass.ripple, kShodashaButtonRipple);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retried, 1);
    expect(tester.takeException(), isNull);
  });
}
