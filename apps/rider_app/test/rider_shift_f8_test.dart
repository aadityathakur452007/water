import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/shift/shift_screen.dart';

class _ShiftF8Api extends ApiClient {
  _ShiftF8Api({
    this.pendingDeclaration = false,
    this.systemPaise = 6000,
    this.monthlyPayPaise = 1200000,
    this.perStopFeePaise = 1500,
  });

  bool pendingDeclaration;
  int systemPaise;
  int? monthlyPayPaise;
  int perStopFeePaise;
  Map<String, dynamic>? lastDeclaration;

  @override
  Map<String, dynamic>? get riderUser => const {
    'id': 'r1',
    'name': 'Raju Rider',
    'phone': '+91 98*** **100',
    'role': 'rider',
  };

  @override
  Future<Map<String, dynamic>> getCashDeclarationPreview() async => {
    'pending_declaration': pendingDeclaration,
    'system_total_paise': systemPaise,
    'duty_ref': '2026-12-26T00:00:00Z',
  };

  @override
  Future<Map<String, dynamic>> submitCashDeclaration({
    required int declaredPaise,
    String note = '',
    bool dutyOff = true,
  }) async {
    lastDeclaration = {
      'declaredPaise': declaredPaise,
      'note': note,
      'dutyOff': dutyOff,
    };
    pendingDeclaration = false;
    return {
      'declaration': {
        'id': 'd1',
        'variance_paise': declaredPaise - systemPaise,
      },
      'duty': {'duty_status': dutyOff ? 'off_duty' : 'on_duty'},
    };
  }

  @override
  Future<Map<String, dynamic>> getRiderEarnings() async => {
    'stops_today': 4,
    'stops_month': 40,
    'monthly_pay_paise': monthlyPayPaise,
    'per_stop_fee_paise': perStopFeePaise,
    'estimated_today_paise': 4 * perStopFeePaise,
    'estimated_month_paise': 40 * perStopFeePaise,
    'is_estimate': true,
  };
}

void main() {
  testWidgets(
    'ShiftScreen renders Estimated Earnings card and duty-off declaration sheet',
    (tester) async {
      final api = _ShiftF8Api();
      String dutyChangedTo = '';

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: ShiftScreen(
            api: api,
            dutyStatus: 'on_duty',
            dutyState: DutyToggleState.idle,
            summary: const {
              'total': 5,
              'delivered': 4,
              'pending': 1,
              'cash_collected_today': 6000,
            },
            onToggleDuty: () async {},
            onDutyChanged: (s) async => dutyChangedTo = s,
            onLogout: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Estimated earnings visible when fee > 0
      await tester.ensureVisible(find.text('Estimated pay'));
      expect(find.text('Estimate'), findsOneWidget);
      expect(find.text('₹12000/mo base + ₹15/stop'), findsOneWidget);
      expect(find.text('₹60'), findsOneWidget);
      expect(find.text('₹600'), findsOneWidget);

      // Tap Go Off Duty -> opens cash declaration sheet instead of plain confirm
      await tester.ensureVisible(find.text('Go Off Duty'));
      await tester.tap(find.text('Go Off Duty'));
      await tester.pumpAndSettle();

      expect(find.text('Shift cash declaration'), findsOneWidget);
      expect(find.text('Exact match'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '50');
      await tester.pump();
      expect(find.text('Short ₹10'), findsOneWidget);

      await tester.tap(find.text('Submit & Go Off Duty'));
      await tester.pumpAndSettle();

      expect(api.lastDeclaration, {
        'declaredPaise': 5000,
        'note': '',
        'dutyOff': true,
      });
      expect(dutyChangedTo, 'off_duty');
    },
  );

  testWidgets(
    'ShiftScreen prompts declaration first when pendingDeclaration blocks Start Duty',
    (tester) async {
      final api = _ShiftF8Api(
        pendingDeclaration: true,
        systemPaise: 9000,
        monthlyPayPaise: null,
        perStopFeePaise: 0,
      );
      var toggled = false;

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: ShiftScreen(
            api: api,
            dutyStatus: 'off_duty',
            dutyState: DutyToggleState.idle,
            summary: const {'total': 0, 'delivered': 0, 'pending': 0},
            onToggleDuty: () async => toggled = true,
            onLogout: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Earnings hidden when no pay configured
      expect(find.text('Estimated pay'), findsNothing);
      expect(find.textContaining('Cash declaration required:'), findsOneWidget);

      await tester.tap(find.text('Start Duty'));
      await tester.pumpAndSettle();
      expect(find.text('Declare missed shift'), findsOneWidget);

      await tester.tap(find.text('Submit Declaration'));
      await tester.pumpAndSettle();
      expect(api.lastDeclaration?['dutyOff'], isFalse);
      expect(api.lastDeclaration?['declaredPaise'], 9000);
      expect(toggled, isTrue);
    },
  );
}
