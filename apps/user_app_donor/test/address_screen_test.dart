import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _EmptyAddressApi extends ApiClient {
  _EmptyAddressApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listAddresses() async => [];
}

class _PopulatedAddressApi extends ApiClient {
  _PopulatedAddressApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listAddresses() async => [
        {
          'id': 'addr-1',
          'label': 'Home',
          'type': 'home',
          'phone': '9876543210',
          'pincode': '462001',
          'formatted': '123, Main Road, Bhopal',
          'landmark': 'Near Park',
          'has_lift': true,
          'is_default': true,
          'lat': 23.2599,
          'lng': 77.4126,
          'house': '123',
          'street': 'Main Road',
          'area': 'MP Nagar',
        },
        {
          'id': 'addr-2',
          'label': 'Work',
          'type': 'office',
          'phone': '9876543211',
          'pincode': '462016',
          'formatted': '456, Kolar Road, Bhopal',
          'landmark': 'Opp Bank',
          'has_lift': false,
          'is_default': false,
          'lat': 23.2324,
          'lng': 77.4295,
          'house': '456',
          'street': 'Kolar Road',
          'area': 'Chuna Bhatti',
        },
      ];
}

class _ThreeAddressApi extends ApiClient {
  _ThreeAddressApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listAddresses() async => [
        {
          'id': 'addr-1',
          'label': 'Home',
          'type': 'home',
          'phone': '9876543210',
          'pincode': '462001',
          'formatted': '123, Main Road, Bhopal',
          'landmark': 'Near Park',
          'has_lift': true,
          'is_default': true,
          'lat': 23.2599,
          'lng': 77.4126,
          'house': '123',
          'street': 'Main Road',
          'area': 'MP Nagar',
        },
        {
          'id': 'addr-2',
          'label': 'Work',
          'type': 'office',
          'phone': '9876543211',
          'pincode': '462016',
          'formatted': '456, Kolar Road, Bhopal',
          'landmark': 'Opp Bank',
          'has_lift': false,
          'is_default': false,
          'lat': 23.2324,
          'lng': 77.4295,
          'house': '456',
          'street': 'Kolar Road',
          'area': 'Chuna Bhatti',
        },
        {
          'id': 'addr-3',
          'label': 'Other (Gym)',
          'type': 'other',
          'phone': '9876543212',
          'pincode': '462022',
          'formatted': '789, Shahpura, Bhopal',
          'landmark': 'Near Lake',
          'has_lift': true,
          'is_default': false,
          'lat': 23.2100,
          'lng': 77.4300,
          'house': '789',
          'street': 'Shahpura',
          'area': 'Sector B',
        },
      ];
}

void main() {
  testWidgets('empty state renders AppButton with primary styling for add first', (tester) async {
    final controller = AddressController(api: _EmptyAddressApi());
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        home: AddressScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(addressStrings['emptyTitle']!), findsOneWidget);
    final buttonFinder = find.widgetWithText(AppButton, addressStrings['addFirst']!);
    expect(buttonFinder, findsOneWidget);
    final appButton = tester.widget<AppButton>(buttonFinder);
    expect(appButton.kind, AppButtonKind.primary);
  });

  testWidgets('populated state renders sticky bottom AppButton and list items without tail button', (tester) async {
    final controller = AddressController(api: _PopulatedAddressApi());
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        home: AddressScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    // Verify address cards are present
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('2 of 3 saved'), findsOneWidget);

    // Verify sticky bottom AppButton is rendered
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.bottomNavigationBar, isNotNull);

    final stickyButtonFinder = find.descendant(
      of: find.byType(SafeArea),
      matching: find.widgetWithText(AppButton, addressStrings['addFirst']!),
    );
    expect(stickyButtonFinder, findsOneWidget);

    // Verify no ElevatedButton is rendered as a list-tail button
    expect(find.byType(ElevatedButton), findsNothing);
  });

  testWidgets('tapping add address opens tag-first sheet with Home, Work, Other tags and no map', (tester) async {
    final controller = AddressController(api: _PopulatedAddressApi());
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: AddressScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    // Tap sticky add button
    final stickyButton = find.descendant(
      of: find.byType(SafeArea),
      matching: find.widgetWithText(AppButton, addressStrings['addFirst']!),
    );
    await tester.tap(stickyButton);
    await tester.pumpAndSettle();

    // Verify modal sheet title, tag chips, and manual Indian address fields
    expect(find.text(addressStrings['addTitle']!), findsWidgets);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Work'), findsWidgets);
    expect(find.text('Other'), findsOneWidget);
    expect(find.text(addressStrings['house']!), findsOneWidget);
    expect(find.text(addressStrings['addressLine']!), findsOneWidget);
    expect(find.text(addressStrings['pincode']!), findsOneWidget);
    expect(find.text(addressStrings['landmark']!), findsOneWidget);
    expect(find.text(addressStrings['lift']!), findsWidgets);

    // Verify lift water logistics helper copy is present
    expect(find.text(addressStrings['liftHelper']!), findsOneWidget);
  });

  testWidgets('reaches 3-address limit: locks add button and informs user', (tester) async {
    final controller = AddressController(api: _ThreeAddressApi());
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        home: AddressScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3 of 3 saved'), findsOneWidget);

    // Verify locked bottom CTA
    final lockedButtonText = 'All 3 address slots used (Home, Work, Other)';
    expect(find.text(lockedButtonText), findsOneWidget);

    // Tap the locked button and verify informative SnackBar
    await tester.tap(find.text(lockedButtonText));
    await tester.pumpAndSettle();

    expect(find.text(addressStrings['maxReached']!), findsOneWidget);
  });

  testWidgets('save address F2 pilot shows Saving -> Address saved dwell then pops without duplicate toast', (tester) async {
    final api = _SavingAddressApi();
    final controller = AddressController(api: api);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: AddressScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppButton, addressStrings['addFirst']!));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, addressStrings['house']!),
      'Flat 12',
    );
    await tester.enterText(
      find.widgetWithText(TextField, addressStrings['addressLine']!),
      'Arera Colony',
    );
    await tester.enterText(
      find.widgetWithText(TextField, addressStrings['pincode']!),
      '462016',
    );
    await tester.pump();

    await tester.ensureVisible(find.text(addressStrings['save']!));
    await tester.tap(find.text(addressStrings['save']!));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));

    expect(find.text(addressStrings['saving']!), findsOneWidget);

    api.completer.complete({
      'id': 'addr-new',
      'label': 'Home',
      'type': 'home',
      'phone': '',
      'pincode': '462016',
      'formatted': 'Flat 12, Arera Colony',
      'has_lift': false,
      'is_default': true,
      'lat': 23.2599,
      'lng': 77.4126,
      'house': 'Flat 12',
      'street': 'Arera Colony',
      'area': '',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    // Success morph visible during 480ms F2 dwell before pop.
    expect(find.text('Address saved'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // Sheet closed and no duplicate toast appeared.
    expect(find.text('Address saved'), findsNothing);
    expect(find.text(addressStrings['saved']!), findsNothing);
    expect(find.text('Flat 12, Arera Colony'), findsOneWidget);
  });
}

class _SavingAddressApi extends ApiClient {
  _SavingAddressApi() : super(accessToken: 'test-token');

  final completer = Completer<Map<String, dynamic>>();
  final List<Map<String, dynamic>> _saved = [];

  @override
  Future<List<dynamic>> listAddresses() async => List<dynamic>.from(_saved);

  @override
  Future<Map<String, dynamic>> windows({
    String? date,
    String? pincode,
    bool allowStale = false,
  }) async => {'date': date ?? '', 'windows': const [], 'serviceable': true};

  @override
  Future<Map<String, dynamic>> createAddress(
    Map<String, dynamic> payload,
  ) async {
    final row = await completer.future;
    _saved.add(row);
    return row;
  }
}
