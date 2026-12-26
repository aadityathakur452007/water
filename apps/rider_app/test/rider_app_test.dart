import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/auth/login_screen.dart';
import 'package:rider_app/features/delivery/delivery_screen.dart';
import 'package:rider_app/features/delivery/widgets/pod_sheet.dart';
import 'package:rider_app/features/shell/rider_shell.dart';
import 'package:rider_app/features/shift/shift_screen.dart';
import 'package:rider_app/main.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _MockRiderApi extends ApiClient {
  _MockRiderApi({this.authed = false});
  final bool authed;

  @override
  bool get isAuthenticated => authed;

  @override
  Map<String, dynamic>? get riderUser => authed
      ? {
          'id': 'r1',
          'name': 'Ramesh Rider',
          'phone': '+919999999999',
          'role': 'rider',
        }
      : null;

  @override
  Future<Map<String, dynamic>> getTodayRoute() async {
    return {
      'rider': riderUser,
      'route_id': 'rt-1',
      'date': '2026-11-02',
      'summary': {'total': 1, 'delivered': 0, 'pending': 1},
      'stops': [
        {
          'id': 'stop-1',
          'seq': 1,
          'status': 'pending',
          'customer_name': 'Ram Sharma',
          'customer_phone': '+919876543210',
          'quantity': 2,
          'empties_expected': 2,
          'payment_mode': 'cod',
          'is_paid': false,
          'amount_due': 14000,
          'address': {
            'formatted': 'Flat 402, Royal Palms, MP Nagar',
            'landmark': 'Near Chetak Bridge',
            'has_lift': true,
          },
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getVendorCustomers() async {
    return {
      'date': '2026-11-02',
      'vendor_id': 'v1',
      'customers': [
        {
          'customer_id': 'vc-1',
          'customer_name': 'Mohan Vendor Cust',
          'customer_phone': '9826000011',
          'is_offline_customer': true,
          'created_via': 'vendor',
          'is_vendor_created': true,
          'subscription_status': 'active',
          'subscription_qty': 2,
          'held': 1,
          'dues': 0,
          'refill_paise': 2800,
          'container_paise': 3000,
          'address': {'formatted': '12 Link Road'},
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> completeDelivery({
    required String stopId,
    required String deliveryOtp,
    int emptiesCount = 0,
    int? fullsGiven,
    int cash = 0,
    bool unpaidToday = false,
    int damagedEmpties = 0,
    int capsMissing = 0,
    String? emptyCondition,
    bool? sealOk,
    String? idempotencyKey,
  }) async {
    return {'status': 'delivered', 'stop_id': stopId};
  }
}

void main() {
  testWidgets(
    'unauthenticated boot mounts LoginScreen Welcome and transitions to Sign In',
    (tester) async {
      final api = _MockRiderApi(authed: false);

      await tester.pumpWidget(RiderApp(api: api));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Shodasha Rider'), findsOneWidget);
      expect(find.text('Login'), findsOneWidget);
      expect(find.text('Need your sign-in code?'), findsOneWidget);

      // Tapping Login persists the hero logo onto the Sign-In form.
      await tester.ensureVisible(find.text('Login'));
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();

      final logoSize = tester.getSize(find.byType(Image));
      expect(logoSize.height, greaterThanOrEqualTo(200));
      expect(find.text('Sign in to Rider'), findsOneWidget);
      expect(find.text('Your Name'), findsOneWidget);
      expect(find.text('Mobile Number'), findsOneWidget);
      expect(find.text('Sign-in Code'), findsOneWidget);
      expect(find.text('Start Delivery Shift'), findsOneWidget);
    },
  );

  testWidgets(
    'authenticated boot mounts RiderShell & DeliveryScreen with clean stop card (no clutter)',
    (tester) async {
      final api = _MockRiderApi(authed: true);

      await tester.pumpWidget(RiderApp(api: api));
      await tester.pumpAndSettle();

      expect(find.byType(RiderShell), findsOneWidget);
      expect(find.byType(DeliveryScreen), findsOneWidget);
      expect(find.text('Ramesh Rider · On duty'), findsOneWidget);
      expect(find.text('Ram Sharma'), findsOneWidget);
      // Decluttered card hides raw phone text (kept via Call icon), #seq, and Lift badge
      expect(find.text('+919876543210'), findsNothing);
      expect(find.text('#1'), findsNothing);
      expect(find.text('Lift Available'), findsNothing);
      expect(find.text('Flat 402, Royal Palms, MP Nagar'), findsOneWidget);
      expect(find.text('2 × 20L Jar'), findsOneWidget);
      expect(find.text('Collect ₹140 Cash'), findsOneWidget);

      // Verify single primary Mark Delivered CTA is rendered
      expect(
        find.widgetWithText(AppGradientButton, 'Mark Delivered'),
        findsOneWidget,
      );

      // Switch to Shift tab via LiquidGlassNavBar
      await tester.tap(find.text('Shift'));
      await tester.pumpAndSettle();
      expect(find.byType(ShiftScreen), findsOneWidget);
      expect(find.text('Shift & account'), findsOneWidget);
    },
  );

  testWidgets(
    'tapping Mark Delivered opens PodSheet with clean header, capped cash input, and OTP input',
    (tester) async {
      final api = _MockRiderApi(authed: true);

      await tester.pumpWidget(RiderApp(api: api));
      await tester.pumpAndSettle();

      // Tap mark delivered button
      await tester.tap(
        find.widgetWithText(AppGradientButton, 'Mark Delivered'),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PodSheet), findsOneWidget);
      expect(find.text('Doorstep handover'), findsOneWidget);

      // Verify decluttered details in PodSheet (no duplicate phone/lift clutter)
      final podFinder = find.byType(PodSheet);
      expect(
        find.descendant(of: podFinder, matching: find.text('Ram Sharma')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: podFinder, matching: find.text('+919876543210')),
        findsNothing,
      );
      expect(
        find.descendant(of: podFinder, matching: find.text('Lift Available')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: podFinder,
          matching: find.text('Flat 402, Royal Palms, MP Nagar'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: podFinder, matching: find.text('2 × 20L Jar')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: podFinder,
          matching: find.text('Customer Delivery OTP'),
        ),
        findsOneWidget,
      );

      expect(find.text('Empty Canes Collected'), findsOneWidget);
      expect(
        find.descendant(of: podFinder, matching: find.text('Collect ₹140')),
        findsOneWidget,
      );
      expect(find.text('Verify & Complete'), findsOneWidget);
      expect(find.text('Cancel stop instead'), findsOneWidget);
    },
  );

  testWidgets(
    'Customers tab hides raw phone text, removes Empties, and caps extra jars at 5',
    (tester) async {
      final api = _MockRiderApi(authed: true);

      await tester.pumpWidget(RiderApp(api: api));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Customers'));
      await tester.pumpAndSettle();

      expect(find.text('Vendor customers'), findsOneWidget);
      expect(find.text('Mohan Vendor Cust'), findsOneWidget);
      expect(find.text('9826000011'), findsNothing);
      expect(find.text('Vendor · No OTP'), findsOneWidget);
      expect(find.text('Quick Deliver (No OTP)'), findsOneWidget);

      // Open Quick Deliver sheet and confirm Empties returned is gone and cap is 5
      await tester.tap(find.text('Quick Deliver (No OTP)'));
      await tester.pumpAndSettle();
      expect(find.text('Empties returned'), findsNothing);
      expect(find.text('20L Water Container (max 5 jars)'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byIcon(Icons.add_circle_outline));
        await tester.pump();
      }
      expect(find.text('5'), findsOneWidget);
      expect(find.text('6'), findsNothing);
    },
  );

  testWidgets(
    'ShiftScreen Log Out F5 pilot confirms first then Logging out -> Logged out 300ms dwell -> onLogout',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _LogoutRiderApi();
      var loggedOut = false;

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: ShiftScreen(
            api: api,
            dutyStatus: 'on_duty',
            dutyState: DutyToggleState.idle,
            summary: const {
              'total': 2,
              'delivered': 1,
              'pending': 1,
              'cash_collected_today': 6000,
            },
            onToggleDuty: () async {},
            onLogout: () => loggedOut = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Log Out'));
      await tester.pumpAndSettle();

      // Confirm sheet first
      expect(find.text('End shift & log out?'), findsOneWidget);
      await tester.tap(find.text('Log Out').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      expect(find.text('Logging out…'), findsOneWidget);
      expect(loggedOut, isFalse);

      api.logoutCompleter.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(find.text('Logged out'), findsOneWidget);
      expect(loggedOut, isFalse);

      await tester.pump(const Duration(milliseconds: 120));
      expect(loggedOut, isTrue);
    },
  );
}

class _LogoutRiderApi extends _MockRiderApi {
  _LogoutRiderApi() : super(authed: true);

  final logoutCompleter = Completer<void>();

  @override
  Future<void> logout() => logoutCompleter.future;
}
