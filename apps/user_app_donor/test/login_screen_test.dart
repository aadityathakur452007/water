import 'package:shodasha_donor/core/api_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/features/auth/auth_controller.dart';
import 'package:shodasha_donor/features/auth/login_screen.dart';

void main() {
  testWidgets(
    'welcome screen renders delivery hero, doorstep water delivery branding, and action buttons',
    (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _controller(_StubAuthApi());
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: DonorLoginScreen(controller: controller)),
      );

      expect(find.text('Shodasha · 20L Delivery'), findsOneWidget);
      expect(find.textContaining('Bhopal'), findsNothing);
      expect(find.text('Morning doorstep delivery'), findsOneWidget);
      expect(find.text('Sealed RO + UV purification'), findsOneWidget);
      expect(find.text('₹0 upfront jar deposit'), findsOneWidget);
      expect(
        find.text('Pure 20L water, delivered each morning'),
        findsOneWidget,
      );
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);
      expect(find.textContaining('Terms & Privacy Policy'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sign-in mode is mobile + password and fits a 360dp phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _controller(_StubAuthApi());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DonorLoginScreen(controller: controller)),
    );

    // Tap Sign in button to switch from Welcome to Sign In mode
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Mobile number'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.textContaining('Verification'), findsNothing);
    expect(find.textContaining('Partner'), findsNothing);
    expect(find.textContaining('Rider'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'create mode asks for name, mobile and password with clean strength indicator',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _controller(_StubAuthApi());
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: DonorLoginScreen(controller: controller)),
      );

      // Tap Create account on welcome screen
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();

      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Mobile number'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Email (optional)'), findsNothing);
      expect(find.text('Confirm password'), findsNothing);
      expect(find.textContaining('Needs:'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty sign-in shows inline phone and password errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _controller(_StubAuthApi());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: DonorLoginScreen(
          controller: controller,
          initialMode: AuthMode.signIn,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final signIn = find.text('Sign in').last;
    await tester.ensureVisible(signIn);
    await tester.tap(signIn);
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(controller.isAuthenticated, isFalse);
  });

  testWidgets('valid sign-in calls the password API once', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _StubAuthApi();
    final controller = _controller(api);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: DonorLoginScreen(
          controller: controller,
          initialMode: AuthMode.signIn,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), '98765 43210');
    await tester.enterText(fields.at(1), 'water123');

    final signIn = find.text('Sign in').last;
    await tester.ensureVisible(signIn);
    await tester.tap(signIn);
    await tester.pumpAndSettle();

    expect(api.loginPhone, '+919876543210');
    expect(api.loginPassword, 'water123');
    expect(controller.isAuthenticated, isTrue);
  });

  testWidgets(
    'registration 409 ACCOUNT_EXISTS pivots to sign-in and focuses password',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _StubAuthApi();
      api.registerError = ApiException(
        code: 'ACCOUNT_EXISTS',
        message: 'This number already has an account',
        statusCode: 409,
      );
      final controller = _controller(api);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: DonorLoginScreen(
            controller: controller,
            initialMode: AuthMode.create,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(4));
      await tester.enterText(fields.at(0), 'Asha');
      await tester.enterText(fields.at(1), '98765 43210');
      await tester.enterText(fields.at(2), 'water123!');

      final createButton = find.text('Create account').last;
      await tester.ensureVisible(createButton);
      await tester.tap(createButton);
      await tester.pumpAndSettle();

      expect(find.text('Welcome back'), findsOneWidget);
      expect(
        find.text('This number already has an account. Sign in.'),
        findsOneWidget,
      );
      final passField = find.byType(TextFormField).at(1);
      final focusNode = tester
          .widget<TextField>(
            find.descendant(of: passField, matching: find.byType(TextField)),
          )
          .focusNode;
      expect(focusNode?.hasFocus, isTrue);
    },
  );

  testWidgets(
    'hero renders 3D delivery hero asset and water delivery tagline',
    (tester) async {
      final controller = _controller(_StubAuthApi());
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: DonorLoginScreen(controller: controller)),
      );

      expect(
        find.text('Pure 20L water, delivered each morning'),
        findsOneWidget,
      );
      expect(find.text('Morning doorstep delivery'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    },
  );

  testWidgets(
    'welcome hero fills 40-55% width-edge-to-edge without floating back button and steps back via PopScope',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var backToGuestCount = 0;
      final controller = _controller(_StubAuthApi());
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: DonorLoginScreen(
            controller: controller,
            onBackToGuest: () => backToGuestCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final heroImage = tester.widget<Image>(find.byType(Image));
      expect(heroImage.fit, BoxFit.cover);
      final heroSize = tester.getSize(find.byType(Image));
      expect(heroSize.width, 390.0);
      expect(heroSize.height / 844.0, greaterThanOrEqualTo(0.40));
      expect(heroSize.height / 844.0, lessThanOrEqualTo(0.55));
      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);

      // Go to Create account, then step back via system PopScope -> Welcome -> Guest.
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.text('Pure 20L water, delivered each morning'),
        findsOneWidget,
      );
      expect(backToGuestCount, 0);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(backToGuestCount, 1);
    },
  );
}

AuthController _controller(_StubAuthApi api) => AuthController(
  api: api,
  store: InMemorySessionStore(),
  deviceId: 'test-device',
);

class _StubAuthApi implements AuthApi {
  String? loginPhone;
  String? loginPassword;

  @override
  Future<AuthSession> login({
    required String phone,
    required String password,
    required String deviceId,
  }) async {
    loginPhone = phone;
    loginPassword = password;
    return AuthSession(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
      role: 'user',
    );
  }

  ApiException? registerError;

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String deviceId,
    String? referrerPhone,
  }) async {
    if (registerError != null) throw registerError!;
    return AuthSession(
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
      role: 'user',
    );
  }

  @override
  Future<AuthSession> refresh({required String refreshToken}) async =>
      throw UnimplementedError();

  @override
  Future<void> logout(String accessToken) async {}
}
