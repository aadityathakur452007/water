import 'package:flutter/material.dart';

import 'core/api_client.dart';
import 'core/theme.dart';
import 'features/auth/login_screen.dart';
import 'features/shell/rider_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: ShodashaTheme.bg,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.water_drop_outlined,
                size: 40,
                color: ShodashaTheme.blue,
              ),
              const SizedBox(height: AppSpacing.md),
              const Text(
                'Something went wrong',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Please reopen this screen to continue.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: ShodashaTheme.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  };
  final api = ApiClient();
  await api.init();
  runApp(RiderApp(api: api));
}

class _AppleBouncingScrollBehavior extends MaterialScrollBehavior {
  const _AppleBouncingScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }
}

class RiderApp extends StatefulWidget {
  const RiderApp({super.key, required this.api});

  final ApiClient api;

  @override
  State<RiderApp> createState() => _RiderAppState();
}

class _RiderAppState extends State<RiderApp> {
  late bool _isAuthenticated;

  @override
  void initState() {
    super.initState();
    _isAuthenticated = widget.api.isAuthenticated;
    widget.api.onUnauthorized = _onLogout;
  }

  @override
  void dispose() {
    if (widget.api.onUnauthorized == _onLogout) {
      widget.api.onUnauthorized = null;
    }
    super.dispose();
  }

  void _onLoginSuccess() {
    setState(() => _isAuthenticated = true);
  }

  void _onLogout() {
    setState(() => _isAuthenticated = false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Shodasha Rider',
      debugShowCheckedModeBanner: false,
      theme: buildShodashaTheme(),
      scrollBehavior: const _AppleBouncingScrollBehavior(),
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final clamped = mq.textScaler.clamp(
          minScaleFactor: 0.85,
          maxScaleFactor: 1.35,
        );
        return MediaQuery(
          data: mq.copyWith(textScaler: clamped),
          child: child ?? const SizedBox.shrink(),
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
            ),
    );
  }
}
