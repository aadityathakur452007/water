// Donor auth gate: cold-start restore splash → real app shell (Guest Mode by default) / auth flow.
//
// Cold starts without a session boot straight into the real customer shell as
// Guest (endowment-first onboarding). Forced 401/403 session expiry or explicit
// sign-in prompts transition cleanly into DonorLoginScreen.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../booking/booking_controller.dart';
import 'auth_api_impl.dart';
import 'auth_controller.dart';
import 'login_screen.dart';
import 'onboarding_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.controller,
    required this.home,
    this.api,
    this.catalogRates,
  });

  static const String onboardingSeenPrefKey = 'shodasha_onboarding_seen_v1';

  final AuthController controller;
  final Widget home;
  final ApiClient? api;
  final CatalogRates? catalogRates;

  /// Opens the redesigned login/signup flow from any descendant screen
  /// while in Guest Mode. Returns `false` if no [AuthGate] ancestor is mounted.
  static bool requestLogin(
    BuildContext context, {
    AuthMode initialMode = AuthMode.welcome,
    String? promptContext,
  }) {
    final state = context.findAncestorStateOfType<_AuthGateState>();
    if (state == null) return false;
    state.openLogin(initialMode: initialMode, promptContext: promptContext);
    return true;
  }

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _ready = false;
  bool _onboardingSeen = true;
  bool _showLogin = false;
  AuthMode? _loginInitialMode;
  String? _promptContext;

  String? _gateNotice;

  void openLogin({
    AuthMode initialMode = AuthMode.welcome,
    String? promptContext,
  }) {
    if (!mounted) return;
    setState(() {
      _loginInitialMode = initialMode;
      _promptContext = promptContext;
      _showLogin = true;
    });
  }

  Future<void> _markOnboardingSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(AuthGate.onboardingSeenPrefKey, true);
    } catch (_) {}
  }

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
    var seen = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen = prefs.getBool(AuthGate.onboardingSeenPrefKey) ?? false;
    } catch (_) {}
    try {
      await widget.controller.restoreSession();
    } catch (_) {
      // restoreSession owns its timeout/error path; belt and braces so no
      // unexpected throw can leave the splash mounted.
    }
    if (!mounted) return;
    final expiryNotice = widget.controller.sessionNotice;
    setState(() {
      _onboardingSeen = seen;
      _gateNotice = expiryNotice;
      _ready = true;
    });
    if (expiryNotice != null) _consumeExpiryNotice();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    if (widget.controller.isAuthenticated) {
      if (_gateNotice != null || _showLogin || _promptContext != null) {
        setState(() {
          _gateNotice = null;
          _showLogin = false;
          _loginInitialMode = null;
          _promptContext = null;
        });
      }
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
        } else if (widget.controller.isAuthenticated &&
            widget.controller.mustChangePassword) {
          child = KeyedSubtree(
            key: const ValueKey('auth-force-password'),
            child: _ForcedPasswordChangeScreen(controller: widget.controller),
          );
        } else if (widget.controller.isAuthenticated) {
          child = KeyedSubtree(
            key: const ValueKey('auth-home'),
            child: widget.home,
          );
        } else if (_showLogin || _gateNotice != null) {
          child = KeyedSubtree(
            key: const ValueKey('auth-login'),
            child: DonorLoginScreen(
              controller: widget.controller,
              notice: _gateNotice,
              initialMode: _loginInitialMode,
              contextPrompt: _promptContext,
              onBackToGuest: _gateNotice == null
                  ? () {
                      if (!mounted) return;
                      setState(() {
                        _showLogin = false;
                        _loginInitialMode = null;
                        _promptContext = null;
                      });
                    }
                  : null,
            ),
          );
        } else if (!_onboardingSeen) {
          child = KeyedSubtree(
            key: const ValueKey('auth-onboarding'),
            child: OnboardingScreen(
              catalogRates: widget.catalogRates,
              onExploreGuest: () {
                unawaited(_markOnboardingSeen());
                if (!mounted) return;
                setState(() {
                  _onboardingSeen = true;
                  _showLogin = false;
                });
              },
              onSignIn: () {
                unawaited(_markOnboardingSeen());
                if (!mounted) return;
                setState(() {
                  _onboardingSeen = true;
                  _loginInitialMode = AuthMode.welcome;
                  _showLogin = true;
                });
              },
            ),
          );
        } else {
          child = KeyedSubtree(
            key: const ValueKey('guest-shell'),
            child: widget.home,
          );
        }
        return AnimatedSwitcher(
          duration: Duration(milliseconds: reduceMotion ? 0 : 380),
          switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (c, anim) {
            if (reduceMotion) return FadeTransition(opacity: anim, child: c);
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.03),
                  end: Offset.zero,
                ).animate(anim),
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.98, end: 1.0).animate(anim),
                  child: c,
                ),
              ),
            );
          },
          child: child,
        );
      },
    );
  }
}

/// Unified sky-water intro using flutter_animate (via shadcn_ui) — no second
/// text-and-spinner splash screen.
class _ForcedPasswordChangeScreen extends StatefulWidget {
  const _ForcedPasswordChangeScreen({required this.controller});

  final AuthController controller;

  @override
  State<_ForcedPasswordChangeScreen> createState() =>
      _ForcedPasswordChangeScreenState();
}

class _ForcedPasswordChangeScreenState
    extends State<_ForcedPasswordChangeScreen> {
  final TextEditingController _pwCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  bool _saving = false;
  bool _saved = false;
  String? _error;

  @override
  void dispose() {
    _pwCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || _saved) return;
    final pw = _pwCtrl.text;
    if (!isValidPassword(pw)) {
      setState(() => _error = authStrings['passwordError']);
      return;
    }
    if (pw != _confirmCtrl.text) {
      setState(() => _error = authStrings['confirmError']);
      return;
    }
    final api = widget.controller.rawAuthApi;
    if (api is! ApiBackedAuthApi) {
      widget.controller.clearMustChangePassword();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await api.changeOwnPassword(pw);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      widget.controller.clearMustChangePassword();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not update password. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 24),
              Text(
                'Set a new password',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'You signed in with a temporary password. Choose a permanent password to continue.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _pwCtrl,
                obscureText: true,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: 'New password',
                  hintText: authStrings['passwordHint'],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _confirmCtrl,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Confirm new password',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.dangerInkOf(context),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              AppButton(
                label: 'Update password',
                kind: AppButtonKind.primary,
                busy: _saving,
                success: _saved,
                busyLabel: 'Updating…',
                successLabel: 'Updated',
                onPressed: (_saving || _saved) ? null : _submit,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _saving ? null : () => widget.controller.logout(),
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthSplash extends StatelessWidget {
  const _AuthSplash();

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isDark = ShodashaTheme.isDark(context);
    final logo = Container(
      width: 96,
      height: 96,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? ShodashaTheme.surfaceElevatedDark.withValues(alpha: 0.92)
            : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: ShodashaTheme.glassBorderTopOf(context),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: ShodashaTheme.blueAccentOf(context).withValues(alpha: 0.16),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Image.asset(
        'assets/logo.png',
        cacheWidth: 192,
        errorBuilder: (_, _, _) => Icon(
          Icons.water_drop_rounded,
          size: 52,
          color: ShodashaTheme.blueAccentOf(context),
        ),
      ),
    );

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? const [Color(0xFF0C2340), Color(0xFF0E1A30), ShodashaTheme.bgDark]
                : const [Color(0xFFBAE6FD), Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
            stops: const [0.0, 0.45, 1.0],
          ),
        ),
        child: Center(
          child: reduceMotion
              ? logo
              : TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 380),
                  curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                  builder: (_, t, child) => Opacity(
                    opacity: t,
                    child: Transform.scale(scale: 0.88 + 0.12 * t, child: child),
                  ),
                  child: logo,
                ),
        ),
      ),
    );
  }
}
