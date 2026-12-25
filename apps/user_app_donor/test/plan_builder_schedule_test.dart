import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/subscriptions/plan_builder_sheet.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_controller.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

void main() {
  testWidgets(
    'PlanBuilderSheet hides refill SKU picker and submits alternate schedule with container mix',
    (tester) async {
      final estimates = <Map<String, dynamic>>[];
      Map<String, dynamic>? createdBody;

      final client = MockClient((req) async {
        if (req.url.path.endsWith('/catalog')) {
          return http.Response(
            jsonEncode({
              'skus': [
                {'id': 'container', 'price_paise': 3000},
              ],
              'deposit_per_jar': 15000,
              'cap_charge': 300,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/addresses')) {
          return http.Response(
            jsonEncode([
              {'id': 'addr-1', 'label': 'Home', 'pincode': '462016'},
            ]),
            200,
          );
        }
        if (req.url.path.endsWith('/subscriptions/estimate')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          estimates.add(body);
          final isAlt = body['schedule_type'] == 'alternate';
          return http.Response(
            jsonEncode({
              'water_bill': 3000,
              'deposit_due': 0,
              'total': 3000,
              'monthly_estimate_paise': isAlt ? 45000 : 90000,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/subscriptions') && req.method == 'POST') {
          createdBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'subscription': {'id': 'sub-alt-1', 'status': 'active'},
              'first_cycle_estimate': {'monthly_estimate_paise': 45000},
            }),
            201,
          );
        }
        return http.Response('{}', 404);
      });

      final api = ApiClient(
        client: client,
        baseUrl: 'https://api.example.test/v1',
        accessToken: 'tok-plan',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: Scaffold(body: PlanBuilderSheet(api: api)),
        ),
      );
      await tester.pumpAndSettle();

      // No refill SKU option; Daily & Alternate days shown instead
      expect(find.text('20L Refill'), findsNothing);
      expect(find.text('Daily'), findsOneWidget);
      expect(find.text('Alternate days'), findsOneWidget);

      await tester.tap(find.text('Alternate days'));
      await tester.pumpAndSettle();
      expect(estimates.any((e) => e['schedule_type'] == 'alternate'), isTrue);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.text('I agree to pay ₹650 if the jar is damaged or lost.'),
      );
      await tester.tap(
        find.text('I agree to pay ₹650 if the jar is damaged or lost.'),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text(subStrings['startPlan']!));
      await tester.tap(find.text(subStrings['startPlan']!));
      await tester.pumpAndSettle();

      expect(createdBody, isNotNull);
      expect(createdBody!['schedule_type'], 'alternate');
      expect(createdBody!['sku_mix'], 'container');
    },
  );
}
