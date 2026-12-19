// Rider welcome & sign-in screen.
// Full-viewport sky-water liquid-glass editorial layout with explicit state machine.


import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';

enum RiderAuthMode { welcome, signIn }

enum _AuthViewState { welcome, form, submitting, rateLocked }

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.api,
    required this.onLoginSuccess,
    this.initialMode,
    this.initialNotice,
  });

  final ApiClient api;
  final VoidCallback onLoginSuccess;
  final RiderAuthMode? initialMode;
  final String? initialNotice;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with RateLimitTicker {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();

  late RiderAuthMode _mode;
  bool _obscureCode = true;
  bool _submitting = false;
  bool _attemptedSubmit = false;
  String? _errorMessage;
  DateTime? _rateLimitUntil;
  int _rateLimitStrikes = 0;

  _AuthViewState get _viewState {
    if (_mode == RiderAuthMode.welcome) return _AuthViewState.welcome;
    if (_submitting) return _AuthViewState.submitting;
    if (_rateLimitSecondsRemaining > 0) return _AuthViewState.rateLocked;
    return _AuthViewState.form;
  }

  @override
  void initState() {
    super.initState();
    // Workers land straight on the sign-in form; welcome stays via Back.
    _mode = widget.initialMode ?? RiderAuthMode.signIn;
    _errorMessage = widget.initialNotice;
  }

  int get _rateLimitSecondsRemaining {
    final until = _rateLimitUntil;
    if (until == null) return 0;
    final ms = until.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  void _switchMode(RiderAuthMode mode) {
    if (_viewState == _AuthViewState.submitting) return;
    setState(() {
      _mode = mode;
      _errorMessage = null;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _codeController.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final state = _viewState;
    if (state == _AuthViewState.submitting ||
        state == _AuthViewState.rateLocked) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _attemptedSubmit = true);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final name = _nameController.text.trim();
    final rawPhone = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    final code = _codeController.text.trim();

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      await widget.api.loginRider(phone: rawPhone, name: name, code: code);
      _rateLimitStrikes = 0;
      _rateLimitUntil = null;
      TextInput.finishAutofillContext();
      if (mounted) {
        widget.onLoginSuccess();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          if (e is ApiException && e.statusCode == 429) {
            _rateLimitStrikes++;
            final gradual = 60 * (1 << (_rateLimitStrikes - 1).clamp(0, 5));
            final serverWait = e.retryAfterSeconds ?? 60;
            final wait = (serverWait > gradual ? serverWait : gradual).clamp(
              60,
              1800,
            );
            _rateLimitUntil = DateTime.now().add(Duration(seconds: wait));
            startRateTimer(() => _rateLimitSecondsRemaining > 0);
            _errorMessage =
                'Too many attempts — please wait before trying again';
          } else if (e is ApiException) {
            _errorMessage = friendlyErrorText(
              e,
              fallback:
                  'Sign-in failed. Please check your details and try again.',
            );
          } else {
            _errorMessage = 'Could not sign in right now. Please try again.';
          }
        });
      }
    }
  }

  Future<void> _openHelp() => showAuthSupportSheet(
    context,
    title: 'Need your sign-in code?',
    body: 'Your 6-digit sign-in code is created by your vendor. Ask your vendor for your code, or contact Shodasha support for help.',
    phone: '+91 93021 90067',
    whatsappText: 'Hello, I need help logging into Shodasha Rider',
    callLabel: 'Call Support',
  );

  @override
  Widget build(BuildContext context) {
    final state = _viewState;

    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 300),
          AuthScaffold(
            builder: (context, minHeight) => state == _AuthViewState.welcome
                ? _buildWelcomeView(minHeight: minHeight)
                : _buildFormView(minHeight: minHeight, state: state),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeView({required double minHeight}) {
    return AuthWelcomeView(
      key: const ValueKey('rider_welcome'),
      minHeight: minHeight,
      top: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          authLogoHero(minHeight),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AuthWelcomeHeader(
                eyebrow: 'Shodasha Rider',
                headline: 'Deliver pure water, every morning',
                eyebrowColor: ShodashaTheme.blue,
              ),
              SizedBox(height: 20),
              AuthPromiseRow(
                icon: Icons.route_outlined,
                title: "Today's stops & route",
                subtitle: 'Clear pending and completed sequence',
                iconColor: ShodashaTheme.blue,
              ),
              SizedBox(height: 10),
              AuthPromiseRow(
                icon: Icons.water_drop_outlined,
                title: 'Cash & empty jar tracking',
                subtitle: 'Zero confusion between plans and COD',
                iconColor: ShodashaTheme.blue,
              ),
              SizedBox(height: 10),
              AuthPromiseRow(
                icon: Icons.verified_user_outlined,
                title: 'Instant customer OTP',
                subtitle: 'Confirm doorstep handover in seconds',
                iconColor: ShodashaTheme.blue,
              ),
            ],
          ),
        ],
      ),
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppGradientButton(
            label: 'Login',
            expand: true,
            onTap: () => _switchMode(RiderAuthMode.signIn),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: _openHelp,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: ShodashaTheme.blueDark,
              ),
              child: const Text(
                'Need your sign-in code?',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormView({
    required double minHeight,
    required _AuthViewState state,
  }) {
    final busy = state == _AuthViewState.submitting;
    final rateLocked = state == _AuthViewState.rateLocked;
    final wait = _rateLimitSecondsRemaining;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return ConstrainedBox(
      key: const ValueKey('rider_form'),
      constraints: BoxConstraints(minHeight: minHeight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RiderPageHeader(
            title: 'Sign in to Rider',
            subtitle: 'Enter your name, mobile number, and vendor code',
            showBack: true,
            onBack: () => _switchMode(RiderAuthMode.welcome),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
            child: Form(
              key: _formKey,
              autovalidateMode: _attemptedSubmit
                  ? AutovalidateMode.onUserInteraction
                  : AutovalidateMode.disabled,
              child: AutofillGroup(
                onDisposeAction: AutofillContextAction.cancel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const AuthFieldLabel('Your Name'),
                    TextFormField(
                      controller: _nameController,
                      enabled: !busy && !rateLocked,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                      style: const TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.ink,
                      ),
                      decoration: authFieldDecoration(
                        hint: 'e.g. Ramesh Kumar',
                        icon: Icons.person_outline_rounded,
                      ),
                      onChanged: (_) {
                        if (_errorMessage != null) {
                          setState(() => _errorMessage = null);
                        }
                      },
                      onFieldSubmitted: (_) => _phoneFocus.requestFocus(),
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'Please enter your name'
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    const AuthFieldLabel('Mobile Number'),
                    TextFormField(
                      controller: _phoneController,
                      focusNode: _phoneFocus,
                      enabled: !busy && !rateLocked,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.telephoneNumber],
                      maxLength: 10,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(10),
                      ],
                      style: const TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: authFieldDecoration(
                        hint: '10-digit registered number',
                        prefix: const AuthPhonePrefix(),
                      ),
                      onChanged: (_) {
                        if (_errorMessage != null) {
                          setState(() => _errorMessage = null);
                        }
                      },
                      onFieldSubmitted: (_) => _codeFocus.requestFocus(),
                      validator: (v) {
                        final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
                        return RegExp(r'^[6-9]\d{9}$').hasMatch(digits)
                            ? null
                            : 'Enter a valid 10-digit mobile number (starting 6–9)';
                      },
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    const AuthFieldLabel('Sign-in Code'),
                    TextFormField(
                      controller: _codeController,
                      focusNode: _codeFocus,
                      enabled: !busy && !rateLocked,
                      obscureText: _obscureCode,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      maxLength: 8,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(8),
                      ],
                      style: const TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: authFieldDecoration(
                        hint: '6-digit code from your vendor',
                        icon: Icons.lock_outline_rounded,
                        suffix: IconButton(
                          onPressed: busy
                              ? null
                              : () => setState(
                                  () => _obscureCode = !_obscureCode,
                                ),
                          tooltip: _obscureCode ? 'Show code' : 'Hide code',
                          icon: Icon(
                            _obscureCode
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 20,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ),
                      onChanged: (_) {
                        if (_errorMessage != null) {
                          setState(() => _errorMessage = null);
                        }
                      },
                      onFieldSubmitted: (_) => _submit(),
                      validator: (v) => (v ?? '').trim().length < 4
                          ? 'Enter the sign-in code your vendor gave you'
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: busy ? null : _openHelp,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: ShodashaTheme.blueDark,
                        ),
                        child: const Text(
                          'Need your sign-in code?',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: AppMotion.easeOut,
                      child: _errorMessage != null
                          ? AuthErrorPanel(message: _errorMessage, wait: wait)
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppGradientButton(
                      label: rateLocked
                          ? 'Wait ${(wait ~/ 60).toString().padLeft(2, '0')}:${(wait % 60).toString().padLeft(2, '0')}'
                          : 'Start Delivery Shift',
                      icon: Icons.two_wheeler_rounded,
                      busy: busy,
                      enabled: !busy && !rateLocked,
                      onTap: (busy || rateLocked) ? null : _submit,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
