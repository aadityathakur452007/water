// Shodasha donor-parity customer app — composition root.
//
// One ApiClient + the proven 032 controllers are shared by the donor UI. Auth
// is mobile + password (034); legacy phone-code sign-in is retired. There is no guest-browse
// path in this clone. Razorpay's publishable key still comes from --dart-define
// and is never hardcoded.

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api_client.dart';
import 'features/auth/auth_api_impl.dart';
import 'core/payment_config.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'features/addresses/address_screen.dart';
import 'features/addresses/selected_address_store.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/auth_gate.dart';
import 'features/booking/booking_controller.dart';
import 'features/household/household.dart';
import 'features/orders/orders_controller.dart';
import 'features/profile/profile_controller.dart';
import 'features/shell/donor_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await precacheShodashaGlass();
  await ShodashaThemeController.instance.init();
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Builder(
      builder: (context) => Material(
        color: ShodashaTheme.bgOf(context),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.water_drop_outlined,
                  size: 40,
                  color: ShodashaTheme.blueAccentOf(context),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Something went wrong here',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Please go back or reopen the screen to try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  };
  runApp(const ShodashaDonorApp());
}

class ShodashaDonorApp extends StatefulWidget {
  const ShodashaDonorApp({super.key});

  @override
  State<ShodashaDonorApp> createState() => _ShodashaDonorAppState();
}

class _ShodashaDonorAppState extends State<ShodashaDonorApp> {
  late final ApiClient _api;
  late final AuthController _auth;
  late final BookingController _booking;
  late final AddressController _addresses;
  late final SelectedAddressStore _selectedStore;
  late final OrdersController _orders;
  late final ProfileController _profile;
  late final HouseholdController _household;
  late final String _deviceId;

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  bool _ready = false;
  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    SchedulerBinding.instance.scheduleTask(() {
      if (!mounted) return;
      for (final path in const [
        'assets/logo.png',
        'assets/20l.jpg',
        'assets/delivery_hero.webp',
      ]) {
        unawaited(precacheImage(AssetImage(path), context));
      }
    }, Priority.idle);
  }

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    _deviceId = await loadOrCreateDeviceId();
    _api = ApiClient(
      deviceId: _deviceId,
      accessTokenGetter: () => _auth.session?.accessToken,
      onUnauthorized: () => _auth.recoverSession(),
      onHouseholdForbidden: () => unawaited(_household.load(silent: true)),
    );
    _auth = AuthController(
      api: ApiBackedAuthApi(_api),
      store: SecureSessionStore(),
      rawApi: _api,
      deviceId: _deviceId,
    );
    _booking = BookingController();
    _addresses = AddressController(api: _api);
    _selectedStore = SelectedAddressStore();
    unawaited(
      _selectedStore.load().then((_) {
        _addresses.bindSelection(_selectedStore);
      }),
    );
    _orders = OrdersController(repo: ApiBackedOrdersRepository(_api));
    _profile = ProfileController(api: _api);
    _household = HouseholdController(api: _api);
    _auth.addListener(_onAuthBoundaryChanged);
    if (mounted) setState(() => _ready = true);
  }

  bool _wasAuthenticated = false;

  void _onAuthBoundaryChanged() {
    final authed = _auth.isAuthenticated;
    if (authed == _wasAuthenticated) return;
    _wasAuthenticated = authed;
    // Auth boundary: never let user B join a GET started by user A, and never
    // render public bytes fetched under the previous session.
    _api.clearInflight();
    _api.clearReadCache();
    if (authed) return;
    _booking.resetUserScoped();
    _addresses.reset();
    _orders.reset();
    _profile.reset();
    _household.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthBoundaryChanged);
    _booking.dispose();
    _addresses.dispose();
    _selectedStore.dispose();
    _orders.dispose();
    _profile.dispose();
    _household.dispose();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ShodashaThemeController.instance,
      builder: (context, _) {
        final mode = ShodashaThemeController.instance.mode;
        if (!_ready) {
          return MaterialApp(
            theme: buildShodashaTheme(),
            darkTheme: buildShodashaDarkTheme(),
            themeMode: mode,
            home: const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        return MaterialApp(
          title: 'Shodasha',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          theme: buildShodashaTheme(),
          darkTheme: buildShodashaDarkTheme(),
          themeMode: mode,
          scrollBehavior: const _AppleBouncingScrollBehavior(),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            final unclamped = mq.textScaler.clamp(minScaleFactor: 0.85);
            return MediaQuery(
              data: mq.copyWith(textScaler: unclamped),
              child: ShodashaThemeTransitionScope(
                child: ShodashaGlassHost(
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
          home: AuthGate(
            controller: _auth,
            api: _api,
            home: DonorShell(
              api: _api,
              auth: _auth,
              booking: _booking,
              addresses: _addresses,
              orders: _orders,
              profile: _profile,
              household: _household,
              razorpayKeyId: kRazorpayKeyId,
            ),
          ),
        );
      },
    );
  }
}

class _AppleBouncingScrollBehavior extends MaterialScrollBehavior {
  const _AppleBouncingScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}
