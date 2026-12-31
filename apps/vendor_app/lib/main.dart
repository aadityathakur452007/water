// Shodasha Vendor app — composition root: theme + ApiClient + auth seams +
// feature controllers + AuthGate → VendorShell. Vendors must log in (no
// guest browse). Base URL via --dart-define=SHODASHA_API_BASE.
// Login is access-code-only (028): phone + admin-issued code, no OTP SDK.

import 'package:material_ui/material_ui.dart';

import 'core/api_client.dart';
import 'features/auth/auth_api_impl.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'core/vendor_locale.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/auth_gate.dart';
import 'features/customers/customers_controller.dart';
import 'features/duty/duty_controller.dart';
import 'features/earnings/earnings_controller.dart';
import 'features/route/route_controller.dart';
import 'features/shell/vendor_shell.dart';
import 'features/stops/stops_controller.dart';
import 'features/support/support_controller.dart';
import 'features/sync/sync_controller.dart';
import 'features/tracking/tracking_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await precacheShodashaGlass();
  ErrorWidget.builder = (FlutterErrorDetails details) => Builder(
        builder: (context) => Material(
          color: ShodashaTheme.bgOf(context),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Text(
                'Something went wrong displaying this section. Please pull to refresh.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ShodashaTheme.mutedOf(context),
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ),
      );
  runApp(const VendorApp());
}

class _AppleBouncingScrollBehavior extends ScrollBehavior {
  const _AppleBouncingScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

class VendorApp extends StatefulWidget {
  const VendorApp({super.key});

  @override
  State<VendorApp> createState() => _VendorAppState();
}

class _VendorAppState extends State<VendorApp> {
  late final ApiClient _api;
  late final ApiClient _liveApi;
  late final AuthController _auth;
  late final DutyController _duty;
  late final RouteController _route;
  late final StopsController _stops;
  late final SyncController _sync;
  late final EarningsController _earnings;
  late final SupportController _support;
  late final CustomersController _customers;
  late final VendorTrackingController _tracking;
  late final String _deviceId;

  bool _ready = false;

  @override
  void initState() {
    super.initState();
    VendorLocaleController.instance.addListener(_onLocaleChange);
    _boot();
  }

  void _onLocaleChange() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(const AssetImage('assets/logo.png'), context);
  }

  Future<void> _boot() async {
    await VendorLocaleController.instance.init();
    await ShodashaThemeController.instance.init();
    _deviceId = await loadOrCreateDeviceId();
    _api = ApiClient(deviceId: _deviceId);
    _auth = AuthController(
      api: ApiBackedAuthApi(_api),
      store: SecureSessionStore(),
      deviceId: _deviceId,
    );
    // Bearer tracks the session without rebuilding controllers after login.
    _liveApi = ApiClient(
      deviceId: _deviceId,
      accessTokenGetter: () => _auth.session?.accessToken,
      tryRefresh: () => _auth.refreshSession(),
      onUnauthorized: () => _auth.expireSession(),
    );
    _auth.onLogoutCleanup = () {
      _tracking.stop();
      return _sync.clearAll();
    };
    final liveApi = _liveApi;
    _duty = DutyController(api: liveApi);
    _route = RouteController(api: liveApi);
    _stops = StopsController(api: liveApi);
    _sync = SyncController(api: liveApi);
    _earnings = EarningsController(api: liveApi);
    _support = SupportController(api: liveApi);
    _customers = CustomersController(api: liveApi);
    _tracking = VendorTrackingController(api: liveApi);
    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    VendorLocaleController.instance.removeListener(_onLocaleChange);
    _auth.dispose();
    _duty.dispose();
    _route.dispose();
    _stops.dispose();
    _sync.dispose();
    _earnings.dispose();
    _support.dispose();
    _customers.dispose();
    _tracking.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ShodashaThemeController.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'Shodasha Partner',
          debugShowCheckedModeBanner: false,
          theme: buildShodashaTheme(),
          darkTheme: buildShodashaDarkTheme(),
          themeMode: ShodashaThemeController.instance.mode,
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
          home: !_ready
              ? const Scaffold(
                  body: Center(
                    child: CircularProgressIndicator(
                      color: ShodashaTheme.emerald,
                    ),
                  ),
                )
              : AuthGate(
                  controller: _auth,
                  home: VendorShell(
                    auth: _auth,
                    duty: _duty,
                    route: _route,
                    stops: _stops,
                    sync: _sync,
                    earnings: _earnings,
                    support: _support,
                customers: _customers,
                tracking: _tracking,
                meLoader: () => _liveApi.me(),
                profileLoader: () => _liveApi.vendorProfile(),
                profileSaver: (fields) => _liveApi.saveVendorProfile(fields),
                api: _liveApi,
              ),
            ),
        );
      },
    );
  }
}
