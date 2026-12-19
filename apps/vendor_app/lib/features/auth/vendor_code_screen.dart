// Vendor Partner welcome & access-code login screen.
// Full-viewport emerald liquid-glass editorial layout with explicit state machine.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart' show kSupportPhone;

import 'package:shodasha_ui/shodasha_ui.dart';

import 'auth_controller.dart';
import 'vendor_strings.dart';

enum VendorAuthMode { welcome, signIn }

enum _AuthViewState { welcome, form, submitting, rateLocked }

class VendorCodeScreen extends StatefulWidget {
  const VendorCodeScreen({
    super.key,
    required this.controller,
    this.initialMode,
  });

  final AuthController controller;
  final VendorAuthMode? initialMode;

  @override
  State<VendorCodeScreen> createState() => _VendorCodeScreenState();
}

class _VendorCodeScreenState extends State<VendorCodeScreen>
    with RateLimitTicker {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();

  late VendorAuthMode _mode;
  bool _obscure = true;

  _AuthViewState get _viewState {
    if (_mode == VendorAuthMode.welcome) return _AuthViewState.welcome;
    if (widget.controller.status == AuthStatus.verifying) {
      return _AuthViewState.submitting;
    }
    if (widget.controller.rateLimitSecondsRemaining > 0) {
      return _AuthViewState.rateLocked;
    }
    return _AuthViewState.form;
  }

  @override
  void initState() {
    super.initState();
    // Workers land straight on the sign-in form; welcome stays via Back.
    _mode = widget.initialMode ?? VendorAuthMode.signIn;
    widget.controller.addListener(_onAuth);
    if (widget.controller.rateLimitSecondsRemaining > 0) {
      startRateTimer(() => widget.controller.rateLimitSecondsRemaining > 0);
    }
  }

  void _onAuth() {
    if (!mounted) return;
    if (widget.controller.rateLimitSecondsRemaining > 0) {
      startRateTimer(() => widget.controller.rateLimitSecondsRemaining > 0);
    }
    setState(() {});
  }

  void _switchMode(VendorAuthMode mode) {
    if (_viewState == _AuthViewState.submitting) return;
    widget.controller.clearError();
    setState(() => _mode = mode);
  }

  Future<void> _submit() async {
    final state = _viewState;
    if (state == _AuthViewState.submitting ||
        state == _AuthViewState.rateLocked) {
      return;
    }
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final ok = await widget.controller.codeLogin(_phone.text, _code.text);
    if (ok) {
      TextInput.finishAutofillContext();
    }
  }

  Future<void> _openSupport() => showAuthSupportSheet(
    context,
    title: 'Need help logging in?',
    body: 'Partner access codes are issued by Shodasha Admin. Call or message us on WhatsApp if you need a new code or help signing in.',
    phone: kSupportPhone,
    whatsappText: 'Hello Admin, I need help logging into Shodasha Partner',
    callLabel: 'Call Admin',
    callIcon: Icons.call_rounded,
    whatsappIcon: Icons.chat_bubble_outline_rounded,
  );

  @override
  void dispose() {
    widget.controller.removeListener(_onAuth);
    _phone.dispose();
    _code.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = _viewState;

    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 300),
          AuthScaffold(
            builder: (context, minHeight) => state == _AuthViewState.welcome
                ? _buildWelcomeView(
                    key: const ValueKey('welcome'),
                    minHeight: minHeight,
                  )
                : _buildFormView(key: const ValueKey('form'), state: state),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeView({Key? key, required double minHeight}) {
    return AuthWelcomeView(
      key: key,
      minHeight: minHeight,
      top: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          authLogoHero(minHeight),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AuthWelcomeHeader(
                  eyebrow: vendorStringsHi['appName']!,
                  headline: 'Manage daily routes, jars, and cash collections',
                ),
                const SizedBox(height: 20),
                const AuthPromiseRow(
                  icon: Icons.route_outlined,
                  title: "Today's route & OTP doorstep handover",
                ),
                const SizedBox(height: 12),
                const AuthPromiseRow(
                  icon: Icons.payments_outlined,
                  title: 'Instant jar & cash collection tracking',
                ),
                const SizedBox(height: 12),
                const AuthPromiseRow(
                  icon: Icons.two_wheeler_outlined,
                  title: 'Fleet rider & customer management',
                ),
              ],
            ),
          ),
        ],
      ),
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppGradientButton(
            label: vendorStringsHi['loginGo']!,
            expand: true,
            onTap: () => _switchMode(VendorAuthMode.signIn),
          ),
          const SizedBox(height: 10),
          Center(
            child: TextButton(
              onPressed: _openSupport,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: ShodashaTheme.blueDark,
              ),
              child: const Text(
                'Need help? Contact Admin',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.blueDark,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormView({Key? key, required _AuthViewState state}) {
    final c = widget.controller;
    final busy = state == _AuthViewState.submitting;
    final wait = c.rateLimitSecondsRemaining;
    final rateLocked = state == _AuthViewState.rateLocked;

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EmeraldBubbleIconButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                color: ShodashaTheme.ink,
                onPressed: () => _switchMode(VendorAuthMode.welcome),
              ),
              const SizedBox(height: 20),
              Text(
                vendorStringsHi['loginTitle']!,
                style: const TextStyle(
                  fontSize: 26,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                vendorStringsHi['loginSubtitle']!,
                style: const TextStyle(
                  fontSize: 14.5,
                  height: 1.4,
                  color: ShodashaTheme.muted,
                ),
              ),
              const SizedBox(height: 28),
              AuthFieldLabel(vendorStringsHi['phoneLabel']!),
              TextFormField(
                controller: _phone,
                focusNode: _phoneFocus,
                enabled: !busy && !rateLocked,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.telephoneNumber],
                autocorrect: false,
                maxLength: 10,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                style: const TextStyle(
                  fontSize: 16,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: ShodashaTheme.ink,
                ),
                decoration: authFieldDecoration(
                  hint: vendorStringsHi['phoneHint']!,
                  prefix: const AuthPhonePrefix(),
                ),
                onChanged: (_) => c.clearError(),
                onFieldSubmitted: (_) => _codeFocus.requestFocus(),
                validator: (v) => isValidIndianPhone(v ?? '')
                    ? null
                    : vendorStringsHi['phoneError'],
              ),
              const SizedBox(height: AppSpacing.lg),
              AuthFieldLabel(vendorStringsHi['codeLabel']!),
              TextFormField(
                controller: _code,
                focusNode: _codeFocus,
                enabled: !busy && !rateLocked,
                obscureText: _obscure,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                maxLength: 32,
                style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
                decoration: authFieldDecoration(
                  hint: vendorStringsHi['codeHint']!,
                  icon: Icons.lock_outline_rounded,
                  suffix: IconButton(
                    onPressed: busy
                        ? null
                        : () => setState(() => _obscure = !_obscure),
                    tooltip: _obscure ? 'Show code' : 'Hide code',
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ),
                onChanged: (_) => c.clearError(),
                onFieldSubmitted: (_) => _submit(),
                validator: (v) => isValidAccessCode(v ?? '')
                    ? null
                    : vendorStringsHi['codeError'],
              ),
              const SizedBox(height: AppSpacing.xs),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: busy ? null : _openSupport,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: const Text(
                    'Need help? Contact Admin',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blueDark,
                    ),
                  ),
                ),
              ),
              if (c.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AuthErrorPanel(message: c.errorMessage, wait: wait),
              ],
              const SizedBox(height: AppSpacing.md),
              AppGradientButton(
                label: busy
                    ? vendorStringsHi['loggingIn']!
                    : vendorStringsHi['loginGo']!,
                busy: busy,
                expand: true,
                height: 50,
                onTap: (busy || rateLocked) ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
