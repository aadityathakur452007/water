import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_donor/features/auth/auth_controller.dart';
import 'package:shodasha_donor/features/profile/donor_profile_screen.dart';
import 'package:shodasha_donor/features/profile/edit_profile_sheet.dart';
import 'package:shodasha_donor/features/profile/profile_controller.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _FakeProfileApi extends ApiClient {
  _FakeProfileApi() : super(accessToken: 'test-token');

  Completer<Map<String, dynamic>>? patchCompleter;

  @override
  Future<Map<String, dynamic>> patchMe(Map<String, dynamic> body) {
    if (patchCompleter != null) return patchCompleter!.future;
    return Future.value({
      'id': 'usr-1',
      'name': body['name'] ?? 'Aditya Thakur',
      'phone': '7828442476',
      'email': body['email'] ?? 'aditya@example.com',
    });
  }

  @override
  Future<Map<String, dynamic>> me() async => {
    'id': 'usr-1',
    'name': 'Aditya Thakur',
    'phone': '7828442476',
    'email': 'aditya@example.com',
  };

  @override
  Future<List<dynamic>> listAddresses() async => [
    {
      'id': 'addr-1',
      'label': 'Home',
      'type': 'home',
      'phone': '7828442476',
      'pincode': '462001',
      'formatted': '123, Main Road, Bhopal',
      'landmark': 'Near Park',
      'has_lift': true,
      'is_default': true,
      'lat': 23.2599,
      'lng': 77.4126,
    },
  ];
}

class _FakeAuthApi implements AuthApi {
  @override
  Future<AuthSession> login({
    required String phone,
    required String password,
    required String deviceId,
  }) async => AuthSession(
    accessToken: 'test-token',
    refreshToken: 'refresh-token',
    expiresAt: DateTime.now().add(const Duration(days: 1)),
    role: 'user',
  );

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String deviceId,
    String? referrerPhone,
  }) async => throw UnimplementedError();

  @override
  Future<AuthSession> refresh({required String refreshToken}) async =>
      throw UnimplementedError();

  @override
  Future<void> logout(String accessToken) async {}
}

void main() {
  testWidgets(
    'DonorProfileScreen renders surface AppBar and 2 clean customer stats without session vanity',
    (tester) async {
      final api = _FakeProfileApi();
      final auth = AuthController(
        api: _FakeAuthApi(),
        store: InMemorySessionStore(),
        deviceId: 'test-device',
      );
      addTearDown(auth.dispose);
      await auth.login(rawPhone: '7828442476', password: 'test-pass1');

      final profile = ProfileController(api: api);
      final addresses = AddressController(api: api);

      await profile.load();
      await addresses.load();

      await tester.pumpWidget(
        MaterialApp(
          home: DonorProfileScreen(
            auth: auth,
            controller: profile,
            addressController: addresses,
            orderCount: 5,
            onOpenWallet: () {},
            onOpenNotifications: () {},
            onOpenSupport: () {},
            onOpenSubscriptions: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify unified SkyWaterPageHeader over SkyWaterBackdrop
      expect(find.byType(SkyWaterBackdrop), findsOneWidget);
      final header = tester.widget<SkyWaterPageHeader>(
        find.byType(SkyWaterPageHeader),
      );
      expect(header.title, 'Profile');

      // 2. Verify identity card info
      expect(find.text('Aditya Thakur'), findsOneWidget);
      expect(find.text('7828442476'), findsOneWidget);
      expect(find.text('aditya@example.com'), findsOneWidget);

      // 3. Verify 2 customer stats are rendered
      expect(find.text('Orders'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Addresses'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      // 4. Verify vanity "Session: Active" is omitted
      expect(find.text('Session'), findsNothing);
      expect(find.text('Active'), findsNothing);
    },
  );

  testWidgets(
    'Tapping Water quality opens modal with sanitized Bhopal purification copy',
    (tester) async {
      final api = _FakeProfileApi();
      final auth = AuthController(
        api: _FakeAuthApi(),
        store: InMemorySessionStore(),
        deviceId: 'test-device',
      );
      addTearDown(auth.dispose);
      await auth.login(rawPhone: '7828442476', password: 'test-pass1');

      final profile = ProfileController(api: api);
      final addresses = AddressController(api: api);

      await profile.load();
      await addresses.load();

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: DonorProfileScreen(
            auth: auth,
            controller: profile,
            addressController: addresses,
            orderCount: 0,
            onOpenWallet: () {},
            onOpenNotifications: () {},
            onOpenSupport: () {},
            onOpenSubscriptions: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll until Water quality tile is visible
      await tester.scrollUntilVisible(
        find.text('Water quality'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.pumpAndSettle();

      // Tap Water quality tile
      await tester.tap(find.text('Water quality'));
      await tester.pumpAndSettle();

      // Verify modal title and sanitized copy
      expect(find.text('Water quality'), findsWidgets);
      expect(
        find.textContaining(
          'Every Shodasha 20L can undergoes automated 9-stage purification',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('live plant telemetry'), findsNothing);
      expect(find.textContaining('API does not expose it'), findsNothing);
    },
  );

  testWidgets(
    'EditProfileSheet F2 shows Saving -> Profile saved dwell then pops without duplicate toast',
    (tester) async {
      final api = _FakeProfileApi();
      api.patchCompleter = Completer<Map<String, dynamic>>();
      final profile = ProfileController(api: api);
      await profile.load();

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: TextButton(
                  onPressed: () => showAppSheet<bool>(
                    context: ctx,
                    enableDrag: false,
                    builder: (_) => EditProfileSheet(controller: profile),
                  ),
                  child: const Text('Open Edit'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Edit'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Aditya T');
      await tester.pump();
      await tester.tap(find.byKey(const Key('profile-save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      expect(find.text('Saving…'), findsOneWidget);

      api.patchCompleter!.complete({
        'id': 'usr-1',
        'name': 'Aditya T',
        'phone': '7828442476',
        'email': 'aditya@example.com',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.text('Profile saved'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('Profile saved'), findsNothing);
      expect(find.text('Profile updated.'), findsNothing);
      expect(find.byType(EditProfileSheet), findsNothing);
    },
  );

  testWidgets(
    'DonorProfileScreen Log out F5 confirms then Logged out 300ms dwell -> logout',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _FakeProfileApi();
      final auth = AuthController(
        api: _FakeAuthApi(),
        store: InMemorySessionStore(),
        deviceId: 'test-device',
      );
      addTearDown(auth.dispose);
      await auth.login(rawPhone: '7828442476', password: 'test-pass1');

      final profile = ProfileController(api: api);
      final addresses = AddressController(api: api);
      await profile.load();
      await addresses.load();

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: DonorProfileScreen(
            auth: auth,
            controller: profile,
            addressController: addresses,
            orderCount: 1,
            onOpenWallet: () {},
            onOpenNotifications: () {},
            onOpenSupport: () {},
            onOpenSubscriptions: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Log out'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();

      // Confirm sheet renders first; auth still logged in.
      expect(find.text('Log out?'), findsOneWidget);
      expect(auth.session, isNotNull);

      await tester.tap(find.widgetWithText(AppButton, 'Log out').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.text('Logged out'), findsOneWidget);
      expect(auth.session, isNotNull);

      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(auth.session, isNull);
    },
  );
}
