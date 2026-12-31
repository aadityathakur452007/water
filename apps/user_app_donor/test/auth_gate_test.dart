import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/auth/auth_controller.dart';
import 'package:shodasha_donor/features/auth/auth_gate.dart';
import 'package:shodasha_donor/features/subscriptions/plan_builder_sheet.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'cold boot without prior session enters real app shell as Guest without false error notice',
    (tester) async {
      final controller = AuthController(
        api: _NoopAuthApi(),
        store: InMemorySessionStore(),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            controller: controller,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Column(
                  children: [
                    const Text('HOME_SHELL'),
                    TextButton(
                      onPressed: () => AuthGate.requestLogin(ctx),
                      child: const Text('Go Login'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Unified sky-water splash while restore is in flight (no second text screen)
      expect(find.byKey(const ValueKey('auth-splash')), findsOneWidget);
      expect(
        find.text('Pure 20L water, delivered each morning'),
        findsNothing,
      );

      // Let restoreSession complete and AuthGate switch straight to guest shell
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('guest-shell')), findsOneWidget);
      expect(find.text('HOME_SHELL'), findsOneWidget);

      // Requesting login opens redesigned DonorLoginScreen cleanly.
      await tester.tap(find.text('Go Login'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auth-login')), findsOneWidget);
      expect(
        find.text('Pure 20L water, delivered each morning'),
        findsOneWidget,
      );

      // Must NOT show false negative restore failure notice
      expect(find.textContaining("Couldn't restore"), findsNothing);
      expect(find.textContaining('Sign in again'), findsNothing);
    },
  );

  testWidgets(
    'forced logout / session expiry notice is displayed on AuthGate',
    (tester) async {
      final store = InMemorySessionStore();
      final controller = AuthController(api: _NoopAuthApi(), store: store);
      addTearDown(controller.dispose);

      // Seed expired notice via forceLogout
      await controller.forceLogout(sessionExpired: true);

      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            controller: controller,
            home: const Scaffold(body: Text('HOME_SHELL')),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      // Displays polite session notice
      expect(find.text('Please sign in to continue'), findsOneWidget);
    },
  );

  testWidgets(
    'PlanBuilderSheet lets guests customize schedule & jars before requesting sign-in',
    (tester) async {
      final api = _PublicCatalogApi();
      var signInRequested = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: PlanBuilderSheet(
              api: api,
              onSignIn: () => signInRequested = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Guests customize schedule + jars immediately with live preview.
      expect(find.text('Daily'), findsOneWidget);
      expect(find.text('Alternate days'), findsOneWidget);
      await tester.tap(find.text('Alternate days'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add a jar'));
      await tester.pumpAndSettle();
      expect(find.text('~₹900 / month · Alternate days'), findsOneWidget);

      final cta = find.text('Sign in to activate this plan');
      expect(cta, findsOneWidget);
      await tester.ensureVisible(cta);
      await tester.tap(cta);
      await tester.pumpAndSettle();
      expect(signInRequested, isTrue);
    },
  );
}

class _PublicCatalogApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> catalogFresh({bool allowStale = false}) async =>
      {
        'skus': [
          {'id': 'container', 'price_paise': 3000},
        ],
        'deposit_per_jar': 0,
        'cap_charge': 300,
      };
}

class _NoopAuthApi implements AuthApi {
  @override
  Future<AuthSession> login({
    required String phone,
    required String password,
    required String deviceId,
  }) async => throw UnimplementedError();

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
