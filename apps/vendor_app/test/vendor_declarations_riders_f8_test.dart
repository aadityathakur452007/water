import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/duty/duty_controller.dart';
import 'package:vendor_app/features/duty/duty_screen.dart';
import 'package:vendor_app/features/earnings/earnings_controller.dart';
import 'package:vendor_app/features/earnings/earnings_screen.dart';
import 'package:vendor_app/features/riders/riders_screen.dart';

class _VendorF8Api extends ApiClient {
  _VendorF8Api({
    List<Map<String, dynamic>>? riders,
    List<Map<String, dynamic>>? riderDecls,
    List<Map<String, dynamic>>? vendorDecls,
  }) : _riders = riders ?? [],
       _riderDecls = riderDecls ?? [],
       _vendorDecls = vendorDecls ?? [];

  final List<Map<String, dynamic>> _riders;
  final List<Map<String, dynamic>> _riderDecls;
  final List<Map<String, dynamic>> _vendorDecls;

  Map<String, dynamic>? lastCreateRider;
  Map<String, dynamic>? lastUpdateRider;
  Map<String, dynamic>? lastReview;
  Map<String, dynamic>? lastDayClose;
  Map<String, dynamic>? lastSetDuty;

  @override
  Future<List<dynamic>> listRiders() async => _riders;

  @override
  Future<Map<String, dynamic>> createRider({
    required String name,
    required String phone,
    int? monthlyPayPaise,
    int perStopFeePaise = 0,
  }) async {
    lastCreateRider = {
      'name': name,
      'phone': phone,
      'monthlyPayPaise': monthlyPayPaise,
      'perStopFeePaise': perStopFeePaise,
    };
    return {'id': 'r-new', 'name': name, 'phone': '+91$phone'};
  }

  @override
  Future<Map<String, dynamic>> updateRider({
    required String riderId,
    String? name,
    int? monthlyPayPaise,
    bool includeMonthlyPay = false,
    int? perStopFeePaise,
  }) async {
    lastUpdateRider = {
      'riderId': riderId,
      'name': name,
      'monthlyPayPaise': monthlyPayPaise,
      'perStopFeePaise': perStopFeePaise,
    };
    return {'id': riderId, 'name': name};
  }

  @override
  Future<Map<String, dynamic>> earnings({String? shift}) async => {
    'stops_done': 4,
    'cash_total': 12000,
    'rider_cash_today': 6000,
    'vendor_cash_today': 6000,
    'upi_total': 0,
    'in_hand': 18000,
    'per_stop_fee': 500,
    'earned_payout': 2000,
  };

  @override
  Future<Map<String, dynamic>> vendorAnalytics({int days = 7}) async => {};

  @override
  Future<Map<String, dynamic>> cashDeclarations({int limit = 50}) async => {
    'in_hand_paise': 18000,
    'rider_declarations': _riderDecls,
    'vendor_declarations': _vendorDecls,
  };

  @override
  Future<Map<String, dynamic>> reviewRiderCashDeclaration({
    required String declarationId,
    required String action,
    String note = '',
  }) async {
    lastReview = {'id': declarationId, 'action': action};
    return {
      'declaration': {'id': declarationId, 'status': '${action}ed'},
    };
  }

  @override
  Future<Map<String, dynamic>> submitVendorCashDeclaration({
    required int declaredPaise,
    String note = '',
  }) async {
    lastDayClose = {'declaredPaise': declaredPaise, 'note': note};
    return {
      'declaration': {'id': 'vd-1', 'declared_paise': declaredPaise},
    };
  }

  @override
  Future<Map<String, dynamic>> vendorProfile() async => {'on_duty': true};

  @override
  Future<Map<String, dynamic>> todayRoute({String? date}) async => {
    'stops': const [],
  };

  @override
  Future<Map<String, dynamic>> setDuty(
    bool on, {
    int? declaredPaise,
    String note = '',
  }) async {
    lastSetDuty = {'on': on, 'declaredPaise': declaredPaise, 'note': note};
    return {'duty_on': on, 'repooled': 0};
  }
}

void main() {
  testWidgets('RidersScreen edits rider name and pay fields', (tester) async {
    final api = _VendorF8Api(
      riders: [
        {
          'id': 'r1',
          'name': 'Mohan',
          'phone': '+919876543210',
          'suspended': 0,
          'monthly_pay_paise': 1000000,
          'per_stop_fee_paise': 1500,
        },
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: RidersScreen(api: api),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('₹10000/mo + ₹15/stop'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Edit rider & pay'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Mohan Kumar');
    await tester.enterText(fields.at(1), '12000');
    await tester.enterText(fields.at(2), '20');
    await tester.tap(find.text('Save rider'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(api.lastUpdateRider, {
      'riderId': 'r1',
      'name': 'Mohan Kumar',
      'monthlyPayPaise': 1200000,
      'perStopFeePaise': 2000,
    });
  });

  testWidgets(
    'EarningsScreen confirms rider declaration and submits day close',
    (tester) async {
      final api = _VendorF8Api(
        riderDecls: [
          {
            'id': 'rd-1',
            'actor_name': 'Mohan',
            'system_total_paise': 6000,
            'declared_paise': 5000,
            'variance_paise': -1000,
            'status': 'submitted',
            'note': 'Short note',
          },
        ],
      );
      final ctrl = EarningsController(api: api);

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: EarningsScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Confirm'), 300);
      await tester.pumpAndSettle();
      expect(find.text('Short Rs 10'), findsOneWidget);

      await tester.ensureVisible(find.text('Confirm'));
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(api.lastReview, {'id': 'rd-1', 'action': 'confirm'});

      await tester.scrollUntilVisible(
        find.text('Declare Day-Close Cash'),
        -300,
      );
      await tester.ensureVisible(find.text('Declare Day-Close Cash'));
      await tester.tap(find.text('Declare Day-Close Cash'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '180');
      await tester.tap(find.text('Submit Declaration'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(api.lastDayClose, {'declaredPaise': 18000, 'note': ''});
    },
  );

  testWidgets('DutyScreen declares day-close cash before going off duty', (
    tester,
  ) async {
    final api = _VendorF8Api();
    final ctrl = DutyController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: DutyScreen(controller: ctrl, api: api),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(AppSwitch));
    await tester.pumpAndSettle();
    expect(find.text('Turn off duty?'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '175');
    await tester.tap(find.text('Yes, turn off'));
    await tester.pumpAndSettle();

    expect(api.lastSetDuty?['on'], isFalse);
    expect(api.lastSetDuty?['declaredPaise'], 17500);
  });
}
