// 055: vendor privacy page + in-app deletion request (callbacks faked).

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/features/legal/privacy_policy_screen.dart';

void main() {
  testWidgets('renders deletion section and schedules on request', (tester) async {
    tester.view.physicalSize = const Size(480, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var requests = 0;
    var signedOut = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: PrivacyPolicyScreen(
          onRequestDeletion: () async {
            requests++;
            return {'purge_after': '2027-01-27T00:00:00+00:00'};
          },
          onDeleted: () => signedOut = true,
        ),
      ),
    );

    expect(find.text('3. Account deletion'), findsOneWidget);
    expect(find.textContaining('20 days'), findsWidgets);

    await tester.tap(find.text('Request Account & Data Deletion'));
    await tester.pumpAndSettle();
    expect(find.text('Request deletion'), findsOneWidget);

    await tester.tap(find.text('Request deletion'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.textContaining('Deletion scheduled for'), findsOneWidget);
    expect(find.textContaining('27 Jan 2027'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(signedOut, isTrue);
  });
}
