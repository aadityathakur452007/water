import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/shell/guest_home_screen.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

void main() {
  testWidgets('GuestHomeScreen resolves public pincode catalog without auth', (
    tester,
  ) async {
    String? requestedPath;
    final mock = MockClient((req) async {
      requestedPath = req.url.toString();
      if (req.url.queryParameters['pincode'] == '462001') {
        return http.Response(
          jsonEncode({
            'serviceable': true,
            'skus': [
              {'id': 'container', 'price_paise': 3200},
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'serviceable': false, 'skus': []}), 200);
    });
    final api = ApiClient(client: mock, deviceId: 'guest-dev');

    String? requestedAction;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: GuestHomeScreen(
          api: api,
          onRequestAuth: (action, {pincode}) => requestedAction = action,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '462001');
    await tester.tap(find.text('Check'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(requestedPath, contains('/catalog?pincode=462001'));
    expect(find.text('₹32 / jar'), findsOneWidget);

    await tester.tap(find.text('Sign in'));
    expect(requestedAction, 'signin');
  });
}
