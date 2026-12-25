import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:shodasha_ui/src/widgets/button_motion_parts.dart';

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
    expect(find.text('2'), findsOneWidget);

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
    expect(find.byType(GlassSurface), findsNothing);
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

  group('Button state motion', () {
    testWidgets(
      'AppButton idle -> busy -> success locks taps, preserves hue, keeps fixed height, and exposes Semantics',
      (tester) async {
        final haptics = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments?.toString() ?? '');
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        var taps = 0;
        var busy = false;
        var success = false;
        late StateSetter setLocalState;

        await tester.pumpWidget(
          _wrapHost(
            StatefulBuilder(
              builder: (context, setState) {
                setLocalState = setState;
                return Center(
                  child: AppButton(
                    label: 'Save address',
                    kind: AppButtonKind.primary,
                    busy: busy,
                    success: success,
                    busyLabel: 'Saving…',
                    successLabel: 'Address saved',
                    onPressed: () => taps++,
                  ),
                );
              },
            ),
          ),
        );
        final semHandle = tester.ensureSemantics();

        final idleHeight = tester.getSize(find.byType(AppButton)).height;
        expect(idleHeight, 52.0);
        expect(find.text('Save address'), findsOneWidget);

        // Pointer-down triggers light haptic immediately before release.
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(AppButton)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        expect(haptics, contains('HapticFeedbackType.lightImpact'));
        await gesture.up();
        await tester.pump();
        expect(taps, 1);

        // Busy state: crossfades to spinner + busyLabel, locks taps, preserves fill & height.
        setLocalState(() => busy = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Saving…'), findsOneWidget);
        expect(tester.getSize(find.byType(AppButton)).height, idleHeight);

        final busyFill = tester
            .widget<FilledButton>(find.byType(FilledButton))
            .style!
            .backgroundColor!
            .resolve({WidgetState.disabled});
        expect(busyFill, ShodashaTheme.blue);

        final busySem = tester.getSemantics(find.byType(AppButton));
        expect(busySem.value, 'Busy');

        await tester.tap(find.byType(AppButton));
        await tester.pump();
        expect(taps, 1);

        // Success state: keeps button hue, draws white check, shows successLabel, locks taps.
        haptics.clear();
        setLocalState(() {
          busy = false;
          success = true;
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));

        expect(find.byType(DrawnCheckMark), findsOneWidget);
        expect(find.text('Address saved'), findsOneWidget);
        expect(tester.getSize(find.byType(AppButton)).height, idleHeight);

        final successFill = tester
            .widget<FilledButton>(find.byType(FilledButton))
            .style!
            .backgroundColor!
            .resolve({WidgetState.disabled});
        expect(successFill, ShodashaTheme.blue);
        expect(haptics, contains('HapticFeedbackType.mediumImpact'));

        final successSem = tester.getSemantics(find.byType(AppButton));
        expect(successSem.value, 'Success');

        await tester.tap(find.byType(AppButton));
        await tester.pump();
        expect(taps, 1);
        semHandle.dispose();
      },
    );

    testWidgets(
      'AppButton busy -> error returns to idle and re-enables taps without medium haptic when successHaptic is false',
      (tester) async {
        final haptics = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments?.toString() ?? '');
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        var taps = 0;
        var busy = false;
        var success = false;
        late StateSetter setLocalState;

        await tester.pumpWidget(
          _wrapHost(
            StatefulBuilder(
              builder: (context, setState) {
                setLocalState = setState;
                return Center(
                  child: AppButton(
                    label: 'Place order',
                    kind: AppButtonKind.money,
                    busy: busy,
                    success: success,
                    busyLabel: 'Ordering…',
                    successLabel: 'Order placed',
                    successHaptic: false,
                    onPressed: () => taps++,
                  ),
                );
              },
            ),
          ),
        );

        setLocalState(() => busy = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.text('Ordering…'), findsOneWidget);

        // Error recovery: busy -> false returns smoothly to idle and allows retry.
        setLocalState(() => busy = false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.text('Place order'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.tap(find.byType(AppButton));
        await tester.pump();
        expect(taps, 1);

        // successHaptic: false suppresses mediumImpact on completion.
        haptics.clear();
        setLocalState(() => success = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(haptics.where((e) => e.contains('mediumImpact')), isEmpty);
      },
    );

    testWidgets(
      'AppGradientButton idle -> busy -> success replaces trailing icon with white check at fixed 52dp height',
      (tester) async {
        var taps = 0;
        var busy = false;
        var success = false;
        late StateSetter setLocalState;

        await tester.pumpWidget(
          _wrapHost(
            StatefulBuilder(
              builder: (context, setState) {
                setLocalState = setState;
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: AppGradientButton(
                      label: 'Verify & Complete',
                      busy: busy,
                      success: success,
                      busyLabel: 'Verifying…',
                      successLabel: 'Verified',
                      onTap: () => taps++,
                    ),
                  ),
                );
              },
            ),
          ),
        );

        final idleHeight =
            tester.getSize(find.byType(AppGradientButton)).height;
        expect(idleHeight, 52.0);
        expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);

        setLocalState(() => busy = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.text('Verifying…'), findsOneWidget);
        expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
        expect(
          tester.getSize(find.byType(AppGradientButton)).height,
          idleHeight,
        );

        await tester.tap(find.byType(AppGradientButton));
        await tester.pump();
        expect(taps, 0);

        setLocalState(() {
          busy = false;
          success = true;
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));

        expect(find.text('Verified'), findsOneWidget);
        expect(find.byType(DrawnCheckMark), findsOneWidget);
        expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
        expect(
          tester.getSize(find.byType(AppGradientButton)).height,
          idleHeight,
        );
      },
    );

    testWidgets(
      'AppButton and AppGradientButton respect reduced motion (disableAnimations: true)',
      (tester) async {
        var success = false;
        late StateSetter setLocalState;

        await tester.pumpWidget(
          _wrapHost(
            StatefulBuilder(
              builder: (context, setState) {
                setLocalState = setState;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppButton(
                      label: 'Save',
                      success: success,
                      successLabel: 'Saved',
                      onPressed: () {},
                    ),
                    const SizedBox(height: 12),
                    AppGradientButton(
                      label: 'Start plan',
                      success: success,
                      successLabel: 'Plan created',
                      onTap: () {},
                    ),
                  ],
                );
              },
            ),
            reduceMotion: true,
          ),
        );

        setLocalState(() => success = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('Saved'), findsOneWidget);
        expect(find.text('Plan created'), findsOneWidget);
        expect(find.byType(SuccessShiftLabel), findsNWidgets(2));
        expect(find.byType(DrawnCheckMark), findsNWidgets(2));
        // Under reduced motion, no upward translation offset is applied.
        final shiftTransforms = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(SuccessShiftLabel),
            matching: find.byType(Transform),
          ),
        );
        expect(shiftTransforms, isEmpty);
      },
    );
  });
}
