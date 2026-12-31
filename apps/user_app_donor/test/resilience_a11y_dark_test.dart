import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_donor/features/auth/auth_controller.dart';
import 'package:shodasha_donor/features/booking/booking_controller.dart';
import 'package:shodasha_donor/features/home/customer_home_screen.dart';
import 'package:shodasha_donor/features/profile/donor_profile_screen.dart';
import 'package:shodasha_donor/features/profile/profile_controller.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _OfflineRetryHomeApi extends ApiClient {
  _OfflineRetryHomeApi() : super(accessToken: 'test-token');

  bool failRates = false;

  @override
  Future<Map<String, dynamic>> catalogFresh({bool allowStale = false}) =>
      catalog(allowStale: allowStale);

  @override
  Future<Map<String, dynamic>> catalog({bool allowStale = false}) async {
    if (failRates) {
      throw ApiException(
        code: 'NETWORK',
        message: "You're offline. Showing last prices.",
        statusCode: 0,
      );
    }
    return {
      'skus': [
        {'id': 'container', 'price_paise': 3200},
      ],
      'deposit_per_jar': 15000,
      'cap_charge': 300,
    };
  }

  @override
  Future<List<dynamic>> listAddresses() async => [];
}

class _StubProfileApi extends ApiClient {
  _StubProfileApi() : super(accessToken: 'test-token');

  @override
  Future<Map<String, dynamic>> me() async => {
        'id': 'u1',
        'name': 'Riya Sharma',
        'phone': '+919876543210',
      };
}

class _StubAuthApi implements AuthApi {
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
    'Customer Home keeps loaded prices on offline failure, shows offline banner, and recovers on Retry',
    (tester) async {
      final api = _OfflineRetryHomeApi();
      final booking = BookingController(catalog: HttpCatalogApi(api));
      final addresses = AddressController(api: api);

      await booking.refreshRates();
      expect(booking.rates?.containerPaise, 3200);

      api.failRates = true;
      await booking.refreshRates();
      expect(booking.rates?.containerPaise, 3200);
      expect(booking.ratesOffline, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: DonorHomeTab(
              api: api,
              booking: booking,
              addresses: addresses,
              onInstantOrder: () {},
              onSubscribe: () {},
              onOpenAddresses: () {},
              onOpenNotifications: () {},
              onOpenSupport: () {},
              onOrderProduct: ({required int container}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Keeps loaded ₹32 hero rate AND shows offline message with Retry.
      expect(find.text('₹32'), findsWidgets);
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // Tapping Retry when online restores clean live state.
      api.failRates = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text("You're offline"), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Address form restores half-typed draft after closing midway',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _OfflineRetryHomeApi();
      final addresses = AddressController(api: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(body: AddressScreen(controller: addresses)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add delivery address'));
      await tester.pumpAndSettle();

      // Type partial address and close sheet without saving.
      await tester.enterText(
        find.widgetWithText(TextField, 'Flat / House / Floor no.'),
        'B-402 Crystal Heights',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      // Reopen sheet -> draft is preserved!
      await tester.tap(find.text('Add delivery address'));
      await tester.pumpAndSettle();
      expect(find.text('B-402 Crystal Heights'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Profile screen renders theme switcher at 2.2x large text and switches to dark mode',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      ShodashaThemeController.instance.resetForTest(ThemeMode.light);
      final api = _StubProfileApi();
      final auth = AuthController(
        api: _StubAuthApi(),
        store: InMemorySessionStore(),
        deviceId: 'test-device',
      );
      addTearDown(auth.dispose);
      final profile = ProfileController(api: api);
      final addresses = AddressController(api: api);
      await profile.load();

      await tester.pumpWidget(
        ListenableBuilder(
          listenable: ShodashaThemeController.instance,
          builder: (context, _) => MaterialApp(
            theme: buildShodashaTheme(),
            darkTheme: buildShodashaDarkTheme(),
            themeMode: ShodashaThemeController.instance.mode,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.2),
              ),
              child: ShodashaThemeTransitionScope(
                child: ShodashaGlassHost(child: child!),
              ),
            ),
            home: DonorProfileScreen(
              controller: profile,
              addressController: addresses,
              orderCount: 0,
              onOpenWallet: () {},
              onOpenSubscriptions: () {},
              onOpenSupport: () {},
              onOpenNotifications: () {},
              auth: auth,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Dark'),
        find.byType(ListView),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(ShodashaThemeController.instance.mode, ThemeMode.dark);
      final ctx = tester.element(find.byType(ShodashaThemeSelector));
      expect(ShodashaTheme.isDark(ctx), isTrue);
      expect(ShodashaTheme.bgOf(ctx), ShodashaTheme.bgDark);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AddressScreen & Add delivery address sheet render with dark surface/ink contrast in ThemeMode.dark',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _OfflineRetryHomeApi();
      final addresses = AddressController(api: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          darkTheme: buildShodashaDarkTheme(),
          themeMode: ThemeMode.dark,
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(body: AddressScreen(controller: addresses)),
        ),
      );
      await tester.pumpAndSettle();

      final screenCtx = tester.element(find.byType(AddressScreen));
      expect(ShodashaTheme.isDark(screenCtx), isTrue);
      expect(ShodashaTheme.inkOf(screenCtx), ShodashaTheme.inkDark);

      await tester.tap(find.text('Add delivery address'));
      await tester.pumpAndSettle();
      final houseField = find.widgetWithText(TextField, 'Flat / House / Floor no.');
      expect(houseField, findsOneWidget);
      final sheetCtx = tester.element(houseField);
      expect(ShodashaTheme.isDark(sheetCtx), isTrue);
      expect(ShodashaTheme.surfaceOf(sheetCtx), ShodashaTheme.surfaceDark);
      expect(tester.takeException(), isNull);
    },
  );
}
