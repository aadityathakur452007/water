import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'core/api_client.dart';
import 'features/auth/login_screen.dart';
import 'features/shell/rider_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
                  'Something went wrong',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Please reopen this screen to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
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
  final api = ApiClient();
  try {
    await api.init();
  } catch (_) {
    // Corrupted secure storage falls back to signed-out login screen.
  }
  await precacheShodashaGlass();
  await ShodashaThemeController.instance.init();
  runApp(RiderApp(api: api));
}

class RiderApp extends StatefulWidget {
  const RiderApp({super.key, required this.api});

  final ApiClient api;

  @override
  State<RiderApp> createState() => _RiderAppState();
}

class _RiderAppState extends State<RiderApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  late bool _isAuthenticated;
  String? _sessionNotice;

  @override
  void initState() {
    super.initState();
    _isAuthenticated = widget.api.isAuthenticated;
    widget.api.onUnauthorized = _onSessionExpired;
  }

  @override
  void dispose() {
    if (widget.api.onUnauthorized == _onSessionExpired) {
      widget.api.onUnauthorized = null;
    }
    super.dispose();
  }

  void _onLoginSuccess() {
    setState(() {
      _isAuthenticated = true;
      _sessionNotice = null;
    });
  }

  void _onSessionExpired() {
    _navKey.currentState?.popUntil((route) => route.isFirst);
    if (!mounted) return;
    setState(() {
      _isAuthenticated = false;
      _sessionNotice = 'Your session expired. Please sign in again.';
    });
  }

  void _onLogout() {
    _navKey.currentState?.popUntil((route) => route.isFirst);
    if (!mounted) return;
    setState(() {
      _isAuthenticated = false;
      _sessionNotice = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ShodashaThemeController.instance,
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: _navKey,
          title: 'Shodasha Rider',
          debugShowCheckedModeBanner: false,
          theme: buildShodashaTheme(),
          darkTheme: buildShodashaDarkTheme(),
          themeMode: ShodashaThemeController.instance.mode,
          scrollBehavior: const AppleBouncingScrollBehavior(),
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
          home: _isAuthenticated
              ? RiderShell(
                  api: widget.api,
                  onLogout: _onLogout,
                )
              : LoginScreen(
                  api: widget.api,
                  onLoginSuccess: _onLoginSuccess,
                  initialNotice: _sessionNotice,
                  initialMode:
                      _sessionNotice != null ? RiderAuthMode.signIn : null,
                ),
        );
      },
    );
  }
}
