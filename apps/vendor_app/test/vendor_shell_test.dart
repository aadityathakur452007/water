import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/auth/auth_api_impl.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/core/vendor_locale.dart';
import 'package:vendor_app/features/auth/auth_controller.dart';
import 'package:vendor_app/features/customers/customers_controller.dart';
import 'package:vendor_app/features/duty/duty_controller.dart';
import 'package:vendor_app/features/earnings/earnings_controller.dart';
import 'package:vendor_app/features/route/route_controller.dart';
import 'package:vendor_app/features/shell/more_hub_screen.dart';
import 'package:vendor_app/features/shell/vendor_shell.dart';
import 'package:vendor_app/features/stops/stops_controller.dart';
import 'package:vendor_app/features/support/support_controller.dart';
import 'package:vendor_app/features/sync/sync_controller.dart';

void main() {
  testWidgets(
    'VendorShell off-duty shows soft banner & locked route, but allows Earnings & More',
    (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    bool dutyOn = false;

    final mock = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/vendor/profile')) {
          return http.Response(
            jsonEncode({'user_id': 'v1', 'on_duty': dutyOn}),
            200,
          );
      }
      if (p.endsWith('/vendor/duty')) {
        dutyOn = true;
          return http.Response(
            jsonEncode({'duty_on': true, 'since': 'now', 'repooled': 0}),
            200,
          );
      }
      if (p.endsWith('/vendor/routes/today')) {
          return http.Response(
            jsonEncode({
              'route': {'id': 'r1'},
              'stops': [],
              'loading': {},
            }),
            200,
          );
      }
      if (p.endsWith('/vendor/earnings')) {
          return http.Response(
            jsonEncode({
              'shift': '2026-10-31',
              'stops_done': 0,
              'cash_total': 0,
              'upi_total': 0,
              'earned_payout': 0,
              'flagged_stops': 0,
              'flagged_hold': 0,
            }),
            200,
          );
      }
      if (p.endsWith('/vendor/customers')) {
          return http.Response(
            jsonEncode({'date': '2026-10-31', 'customers': []}),
            200,
          );
      }
      if (p.endsWith('/vendor/complaints')) {
        return http.Response(jsonEncode({'complaints': []}), 200);
      }
      return http.Response('not found', 404);
    });

    final api = ApiClient(client: mock, deviceId: 'test-device');
      final auth = AuthController(
        api: ApiBackedAuthApi(api),
        store: InMemorySessionStore(),
      );
    final duty = DutyController(api: api);
    final route = RouteController(api: api);
    final stops = StopsController(api: api);
    final sync = SyncController(api: api);
    final earnings = EarningsController(api: api);
    final support = SupportController(api: api);
    final customers = CustomersController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        home: VendorShell(
          auth: auth,
          duty: duty,
          route: route,
          stops: stops,
          sync: sync,
          earnings: earnings,
          support: support,
          customers: customers,
          meLoader: () async => {'name': 'Vendor 1'},
          api: api,
        ),
      ),
    );
    await tester.pumpAndSettle();

      // Tab 0 shows the off-duty lock only; the sticky banner is suppressed
      // there to avoid duplicate off-duty messaging.
      expect(find.text('Currently Off Duty'), findsNothing);
    expect(find.text('You are currently Off Duty'), findsOneWidget);

      // Switch to Earnings tab (Tab 1) while off duty: banner appears here.
    await tester.tap(find.byIcon(Icons.payments_outlined));
    await tester.pumpAndSettle();
      expect(find.text('Currently Off Duty'), findsOneWidget);
    expect(find.text(vtr('कमाई', 'Earnings')), findsAtLeastNWidgets(1));

    // ADR-292: POS tabs — Customers/Riders are tabs now; More (Tab 4)
    // holds Support/complaints instead of a Support tab.
    await tester.tap(find.byIcon(Icons.grid_view_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(MoreHubScreen), findsOneWidget);
      expect(
        find.text(vtr('सहायता और शिकायत', 'Support & complaints')),
        findsOneWidget,
      );
    expect(find.text(vtr('सिंक स्थिति', 'Sync Log')), findsOneWidget);
    expect(find.text(vtr('प्रोफ़ाइल', 'Profile')), findsOneWidget);

    // Switch back to Today tab (Tab 0)
    await tester.tap(find.byIcon(Icons.today_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Go On Duty'), findsAtLeastNWidgets(1));

    // Tap "Go On Duty" to go on duty
    await tester.tap(find.text('Go On Duty').last);
    await tester.pumpAndSettle();

    // Banner and lock should be gone
    expect(find.text('Currently Off Duty'), findsNothing);
    expect(find.text('You are currently Off Duty'), findsNothing);
    },
  );
}
