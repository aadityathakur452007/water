// Customer sign-in / create-account screen (034, unslop 037, hero redesign 038).
//
// Password auth only. This screen never calls the retired customer auth
// routes. Displays the branded 3D Shodasha delivery hero and provides
// seamless transition between Welcome, Sign In, and Create Account modes.
// Validation, busy, 401/409/422/429, offline and 5xx states all
// live here, and duplicate signup pivots to sign-in without claiming the row.

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../legal/privacy_policy_screen.dart';
import 'auth_controller.dart';

enum AuthMode { welcome, signIn, create }

class DonorLoginScreen extends StatefulWidget {
  const DonorLoginScreen({
    super.key,
    required this.controller,
    this.notice,
    this.initialMode,
  });

  final AuthController controller;
  final String? notice;
  final AuthMode? initialMode;

  @override
  State<DonorLoginScreen> createState() => _DonorLoginScreenState();
}

class _DonorLoginScreenState extends State<DonorLoginScreen>
    with SingleTickerProviderStateMixin, RateLimitTicker {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();

  late final AnimationController _shakeCtrl;
  late AuthMode _mode;
  bool _showPassword = false;
  bool _submitting = false;
  bool _attemptedSubmit = false;
  String? _localNotice;

  AuthController get _auth => widget.controller;

  @override
  void initState() {
    super.initState();
    _mode =
        widget.initialMode ??
        (widget.notice != null ? AuthMode.signIn : AuthMode.welcome);
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _phone.addListener(_onInputChanged);
    _password.addListener(_onInputChanged);
    if (_auth.rateLimitSecondsRemaining > 0) {
      startRateTimer(() => _auth.rateLimitSecondsRemaining > 0);
    }
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    _phone.removeListener(_onInputChanged);
    _password.removeListener(_onInputChanged);
    _name.dispose();
    _phone.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _switchMode(AuthMode mode) {
    if (_submitting) return;
    _auth.clearError();
    setState(() {
      _mode = mode;
      _attemptedSubmit = false;
      _localNotice = null;
    });
  }

  Future<void> _submit() async {
    if (_submitting || _auth.rateLimitSecondsRemaining > 0) return;
    FocusScope.of(context).unfocus();
    setState(() => _attemptedSubmit = true);
    if (!(_formKey.currentState?.validate() ?? false)) {
      HapticFeedback.lightImpact();
      if (!MediaQuery.disableAnimationsOf(context)) {
        _shakeCtrl.forward(from: 0);
      }
      return;
    }

    setState(() {
      _submitting = true;
      _localNotice = null;
    });
    _auth.clearError();

    final ok = _mode == AuthMode.signIn
        ? await _auth.login(rawPhone: _phone.text, password: _password.text)
        : await _auth.register(
            name: _name.text,
            rawPhone: _phone.text,
            password: _password.text,
          );
    if (!mounted) return;

    if (ok) {
      TextInput.finishAutofillContext();
      // AuthGate swaps to the shell on the controller notification.
      setState(() => _submitting = false);
      return;
    }

    if (_auth.lastErrorCode == 'ACCOUNT_EXISTS') {
      _auth.clearError();
      setState(() {
        _mode = AuthMode.signIn;
        _submitting = false;
        _showPassword = false;
        _localNotice = authStrings['accountExists'];
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
      return;
    }

    setState(() => _submitting = false);
    if (_auth.rateLimitSecondsRemaining > 0) {
      startRateTimer(() => _auth.rateLimitSecondsRemaining > 0);
    }
  }

  Future<void> _openSupport() => showAuthSupportSheet(
    context,
    title: 'Forgot password?',
    body: 'For your safety, password resets are handled by Shodasha support. Call or WhatsApp us and we will verify your account and set a new password.',
    phone: kSupportPhone,
    callLabel: 'Call support',
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: AuthScaffold(
        topSafeArea: false,
        bottomExtra: 16,
        subtractInsetsFromMinHeight: true,
        builder: (context, minHeight) => _mode == AuthMode.welcome
            ? KeyedSubtree(
                key: const ValueKey('auth-welcome'),
                child: _buildWelcomeView(minHeight: minHeight),
              )
            : KeyedSubtree(
                key: const ValueKey('auth-form'),
                child: _buildFormView(),
              ),
      ),
    );
  }

  Widget _buildHeroBanner({required bool showBackButton}) {
    return Container(
      width: double.infinity,
      color: Colors.white,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  if (showBackButton)
                    Semantics(
                      button: true,
                      label: 'Back',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          if (_mode != AuthMode.welcome) {
                            _switchMode(AuthMode.welcome);
                          } else if (Navigator.of(context).canPop()) {
                            Navigator.of(context).pop();
                          }
                        },
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.88),
                            shape: BoxShape.circle,
                            boxShadow: ShodashaTheme.subtleCardShadow,
                          ),
                          child: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 16,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(height: 24),
                ],
              ),
            ),
            Image.asset(
              'assets/delivery_hero.png',
              width: double.infinity,
              fit: BoxFit.contain,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWelcomeView({required double minHeight}) {
    return AuthWelcomeView(
      minHeight: minHeight,
      padding: EdgeInsets.zero,
      top: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeroBanner(showBackButton: Navigator.of(context).canPop()),
          ColoredBox(
            color: InkColors.paper,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.notice != null) ...[
                    _banner(widget.notice!, tone: _BannerTone.warning),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  if (_localNotice != null) ...[
                    _banner(_localNotice!, tone: _BannerTone.info),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  const AuthWelcomeHeader(
                    eyebrow: 'Shodasha',
                    headline: 'Pure 20L water, delivered to your doorstep',
                    eyebrowColor: ShodashaTheme.blue,
                  ),
                  const SizedBox(height: 20),
                  const AuthPromiseRow(
                    icon: AppIcons.sun,
                    iconColor: InkHues.amber,
                    title: 'Morning doorstep delivery',
                    subtitle: 'Fresh 20L jars every day',
                  ),
                  const SizedBox(height: 10),
                  const AuthPromiseRow(
                    icon: AppIcons.shield,
                    iconColor: InkHues.blue,
                    title: 'RO + UV purified',
                    subtitle: 'Sealed food-grade 20L jars',
                  ),
                  const SizedBox(height: 10),
                  const AuthPromiseRow(
                    icon: AppIcons.rupee,
                    iconColor: InkHues.green,
                    title: 'Cash on delivery',
                    subtitle: 'Transparent deposit on new jars',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppGradientButton(
              label: 'Login',
              expand: true,
              onTap: () => _switchMode(AuthMode.signIn),
            ),
            const SizedBox(height: 12),
            AppButton(
              label: 'Create an Account',
              kind: AppButtonKind.secondary,
              height: 52,
              onPressed: () => _switchMode(AuthMode.create),
            ),
            const SizedBox(height: 12),
            Center(
              child: InkWell(
                onTap: () => PrivacyPolicyScreen.open(context),
                borderRadius: BorderRadius.circular(4),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text.rich(
                    TextSpan(
                      text: 'By continuing, you agree to our ',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: ShodashaTheme.muted,
                      ),
                      children: [
                        TextSpan(
                          text: 'Terms & Privacy Policy',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: ShodashaTheme.blue,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormView() {
    return Column(
      children: [
        _buildHeroBanner(showBackButton: true),
        ColoredBox(
          color: InkColors.paper,
          child: Column(
            children: [
              if (widget.notice != null)
                _banner(widget.notice!, tone: _BannerTone.warning),
              if (_localNotice != null)
                _banner(_localNotice!, tone: _BannerTone.info),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.md,
                ),
                child: Form(
                  key: _formKey,
                  autovalidateMode: _attemptedSubmit
                      ? AutovalidateMode.onUserInteraction
                      : AutovalidateMode.disabled,
                  child: AutofillGroup(
                    onDisposeAction: AutofillContextAction.cancel,
                    child: _formBody(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _formBody() {
    final create = _mode == AuthMode.create;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          create ? authStrings['createTitle']! : authStrings['signInTitle']!,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: ShodashaTheme.ink,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          create
              ? authStrings['createSubtitle']!
              : authStrings['signInSubtitle']!,
          style: const TextStyle(
            fontSize: 14,
            height: 1.4,
            color: ShodashaTheme.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (create) ...[
          AuthFieldLabel(authStrings['nameLabel']!, weight: FontWeight.w700),
          TextFormField(
            controller: _name,
            enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
            maxLength: 50,
            autocorrect: false,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            inputFormatters: [
              FilteringTextInputFormatter.deny(RegExp('[0-9]')),
              FilteringTextInputFormatter.deny(RegExp(r'^\s')),
              FilteringTextInputFormatter.deny(
                RegExp(r'\s\s'),
                replacementString: ' ',
              ),
            ],
            style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
            decoration: authFieldDecoration(
              fillColor: ShodashaTheme.bg,
              borderRadius: ShodashaTheme.radius,
              hint: authStrings['nameHint']!,
              icon: Icons.person_outline,
            ).copyWith(counterText: ''),
            validator: (value) =>
                isValidUserName(value ?? '') ? null : authStrings['nameError'],
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        AuthFieldLabel(authStrings['phoneLabel']!, weight: FontWeight.w700),
        TextFormField(
          controller: _phone,
          enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.telephoneNumber],
          style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
          decoration: authFieldDecoration(
            fillColor: ShodashaTheme.bg,
            borderRadius: ShodashaTheme.radius,
            hint: authStrings['phoneHint']!,
            prefix: const AuthPhonePrefix(weight: FontWeight.w700),
          ),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(10),
          ],
          validator: (value) => isValidIndianPhone(value ?? '')
              ? null
              : authStrings['phoneError'],
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthFieldLabel(authStrings['passwordLabel']!, weight: FontWeight.w700),
        TextFormField(
          controller: _password,
          focusNode: _passwordFocus,
          enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
          obscureText: !_showPassword,
          textInputAction: TextInputAction.done,
          autofillHints: [
            create ? AutofillHints.newPassword : AutofillHints.password,
          ],
          style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
          decoration:
              authFieldDecoration(
                fillColor: ShodashaTheme.bg,
                borderRadius: ShodashaTheme.radius,
                hint: authStrings['passwordHint']!,
                icon: Icons.lock_outline,
                suffix: _visibilityToggle(
                  visible: _showPassword,
                  onTap: () => setState(() => _showPassword = !_showPassword),
                ),
              ).copyWith(
                errorStyle: create
                    ? const TextStyle(height: 0, fontSize: 0)
                    : null,
              ),
          onFieldSubmitted: (_) => _submit(),
          validator: (value) {
            if (create) {
              return isValidPassword(value ?? '') ? null : '';
            }
            return (value ?? '').isEmpty
                ? authStrings['passwordRequired']
                : null;
          },
        ),
        if (create) ...[const SizedBox(height: 10), _buildPasswordStrength()],
        const SizedBox(height: AppSpacing.sm),
        if (!create)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _submitting ? null : _openSupport,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 6),
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                authStrings['forgotPassword']!,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.blue,
                ),
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        AuthErrorPanel(
          message: _auth.errorMessage,
          wait: _auth.rateLimitSecondsRemaining,
        ),
        AppGradientButton(
          label: create ? authStrings['createGo']! : authStrings['signInGo']!,
          busy: _submitting,
          expand: true,
          onTap: _auth.rateLimitSecondsRemaining > 0 ? null : _submit,
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton(
            onPressed: _submitting
                ? null
                : () => _switchMode(create ? AuthMode.signIn : AuthMode.create),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(
              create ? authStrings['alreadyHere']! : authStrings['newHere']!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blue,
              ),
            ),
          ),
        ),
        if (create) ...[
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: InkWell(
              onTap: () => PrivacyPolicyScreen.open(context),
              borderRadius: BorderRadius.circular(4),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text.rich(
                  TextSpan(
                    text: 'By creating an account, you agree to ',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: ShodashaTheme.muted,
                    ),
                    children: [
                      TextSpan(
                        text: 'Terms & Privacy Policy',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.blue,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _visibilityToggle({
    required bool visible,
    required VoidCallback onTap,
  }) {
    return IconButton(
      onPressed: _submitting ? null : onTap,
      tooltip: visible ? 'Hide password' : 'Show password',
      icon: Icon(
        visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        size: 20,
        color: ShodashaTheme.muted,
      ),
    );
  }

  Widget _shakeWrap(Widget child) {
    return AnimatedBuilder(
      animation: _shakeCtrl,
      builder: (context, c) {
        final t = _shakeCtrl.value;
        final dx = math.sin(t * math.pi * 4) * (1 - t) * 7;
        return Transform.translate(offset: Offset(dx, 0), child: c);
      },
      child: child,
    );
  }

  Widget _buildPasswordStrength() {
    final pw = _password.text;
    final hasLen = pw.runes.length >= 8 && pw.runes.length <= 128;
    final hasLetter = RegExp(r'[A-Za-z]').hasMatch(pw);
    final hasDigit = RegExp(r'\d').hasMatch(pw);
    final hasSpecial = RegExp(r'[^A-Za-z0-9\s]').hasMatch(pw);

    final missing = <String>[
      if (!hasLen) '8+ chars',
      if (!hasLetter) 'letter',
      if (!hasDigit) 'number',
      if (!hasSpecial) 'special char (@ # ! \$)',
    ];
    final metCount = 4 - missing.length;
    final allMet = metCount == 4;
    final showErr = _attemptedSubmit && !allMet;

    return _shakeWrap(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: List.generate(4, (i) {
              final filled = i < metCount;
              final barColor = filled
                  ? ShodashaTheme.blue
                  : (showErr
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFFE2E8F0));
              return Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                  height: 3.5,
                  margin: EdgeInsets.only(right: i < 3 ? 6 : 0),
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                allMet
                    ? Icons.check_circle_rounded
                    : (showErr
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded),
                size: 14,
                color: allMet
                    ? ShodashaTheme.blue
                    : (showErr
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF64748B)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  allMet ? 'Strong password' : 'Needs: ${missing.join(' · ')}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: allMet || showErr
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: allMet
                        ? ShodashaTheme.blue
                        : (showErr
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF64748B)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _banner(String message, {required _BannerTone tone}) {
    final warning = tone == _BannerTone.warning;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        0,
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: warning ? ShodashaTheme.solarTint : const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          border: Border.all(
            color: warning
                ? ShodashaTheme.solarBorder
                : ShodashaTheme.blue.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              warning ? Icons.info_outline : Icons.check_circle_outline,
              size: 18,
              color: warning ? ShodashaTheme.warning : ShodashaTheme.blue,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: warning ? ShodashaTheme.warning : ShodashaTheme.blue,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _BannerTone { warning, info }
