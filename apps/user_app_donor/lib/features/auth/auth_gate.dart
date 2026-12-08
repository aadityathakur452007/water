// Donor auth gate: cold-start restore splash → donor login / customer shell.
//
// Login-first. Session restore is bounded by AuthController.restoreTimeout
// (20s, above the 12s refresh timeout) so a slow keychain or refresh cannot
// strand the splash. 034 adds the one-shot session-expiry notice: a forced
// 401/403 wipe explains why the user is back at login; manual logout and
// transient network failures never get that copy.

import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';
import 'auth_controller.dart';
import 'login_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.controller, required this.home});

  final AuthController controller;
  final Widget home;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _ready = false;

  String? _gateNotice;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onAuthChanged);
    _boot();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onAuthChanged);
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      await widget.controller.restoreSession();
    } catch (_) {
      // restoreSession owns its timeout/error path; belt and braces so no
      // unexpected throw can leave the splash mounted.
    }
    if (!mounted) return;
    final expiryNotice = widget.controller.sessionNotice;
    setState(() {
      _gateNotice = expiryNotice;
      _ready = true;
    });
    if (expiryNotice != null) _consumeExpiryNotice();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    if (widget.controller.isAuthenticated) {
      if (_gateNotice != null) setState(() => _gateNotice = null);
      return;
    }
    final expiryNotice = widget.controller.sessionNotice;
    if (expiryNotice == null) return;
    setState(() => _gateNotice = expiryNotice);
    _consumeExpiryNotice();
  }

  /// Clear the controller's one-shot flag after the frame that displays it.
  void _consumeExpiryNotice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.clearSessionNotice();
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final Widget child;
        if (!_ready) {
          child = const KeyedSubtree(
            key: ValueKey('auth-splash'),
            child: _AuthSplash(),
          );
        } else if (widget.controller.isAuthenticated) {
          child = KeyedSubtree(
            key: const ValueKey('auth-home'),
            child: widget.home,
          );
        } else {
          child = KeyedSubtree(
            key: const ValueKey('auth-login'),
            child: DonorLoginScreen(
              controller: widget.controller,
              notice: _gateNotice,
            ),
          );
        }
        return AnimatedSwitcher(
          duration: Duration(milliseconds: reduceMotion ? 0 : 340),
          switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (c, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
              child: c,
            ),
          ),
          child: child,
        );
      },
    );
  }
}

/// Unified sky-water intro using flutter_animate (via shadcn_ui) — no second
/// text-and-spinner splash screen.
class _AuthSplash extends StatelessWidget {
  const _AuthSplash();

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final logo = Container(
      width: 96,
      height: 96,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: ShodashaTheme.blue.withValues(alpha: 0.16),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Image.asset(
        'assets/logo.png',
        cacheWidth: 192,
        errorBuilder: (_, _, _) => const Icon(
          Icons.water_drop_rounded,
          size: 52,
          color: ShodashaTheme.blue,
        ),
      ),
    );

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFBAE6FD),
              Color(0xFFE0F2FE),
              Color(0xFFFFFFFF),
            ],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: Center(
          child: reduceMotion
              ? logo
              : logo
                    .animate()
                    .fadeIn(
                      duration: const Duration(milliseconds: 360),
                      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                    )
                    .scale(
                      begin: const Offset(0.88, 0.88),
                      end: const Offset(1.0, 1.0),
                      duration: const Duration(milliseconds: 420),
                      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                    )
                    .shimmer(
                      delay: const Duration(milliseconds: 220),
                      duration: const Duration(milliseconds: 900),
                      color: const Color(0x55FFFFFF),
                    ),
        ),
      ),
    );
  }
}
