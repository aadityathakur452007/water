// Vendor Partner welcome & access-code login screen.
// Full-viewport emerald liquid-glass editorial layout with explicit state machine.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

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

class _VendorCodeScreenState extends State<VendorCodeScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();

  late VendorAuthMode _mode;
  bool _obscure = true;
  Timer? _rateTimer;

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
    _mode = widget.initialMode ?? VendorAuthMode.welcome;
    widget.controller.addListener(_onAuth);
    if (widget.controller.rateLimitSecondsRemaining > 0) _startRateTimer();
  }

  void _onAuth() {
    if (!mounted) return;
    if (widget.controller.rateLimitSecondsRemaining > 0 &&
        (_rateTimer == null || !_rateTimer!.isActive)) {
      _startRateTimer();
    }
    setState(() {});
  }

  void _startRateTimer() {
    _rateTimer?.cancel();
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (widget.controller.rateLimitSecondsRemaining <= 0) {
        t.cancel();
      }
      setState(() {});
    });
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

  Future<void> _openSupport() async {
    final digits = kSupportPhone.replaceAll(RegExp(r'\D'), '');
    final call = Uri(scheme: 'tel', path: digits);
    final whatsapp = Uri.parse(
      'https://wa.me/$digits?text=Hello%20Admin%2C%20I%20need%20help%20logging%20into%20Shodasha%20Partner',
    );
    await showAppSheet<void>(
      context: context,
      builder: (ctx) => AppSheet(
        title: 'Need help logging in?',
        onClose: () => Navigator.of(ctx).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Partner access codes are issued by Shodasha Admin. Call or message us on WhatsApp if you need a new code or help signing in.',
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppGradientButton(
              label: 'Call Admin',
              icon: Icons.call_rounded,
              onTap: () async {
                Navigator.of(ctx).pop();
                await _launch(call);
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Message on WhatsApp',
              kind: AppButtonKind.secondary,
              icon: Icons.chat_bubble_outline_rounded,
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _launch(whatsapp);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _launch(Uri uri) async {
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void dispose() {
    _rateTimer?.cancel();
    widget.controller.removeListener(_onAuth);
    _phone.dispose();
    _code.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final state = _viewState;

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 300),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.only(bottom: viewInsets),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: kMaxContentWidth,
                        ),
                        child: AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : AppMotion.normal,
                          switchInCurve: AppMotion.easeOut,
                          switchOutCurve: AppMotion.easeOut,
                          child: state == _AuthViewState.welcome
                              ? _buildWelcomeView(
                                  key: const ValueKey('welcome'),
                                  minHeight: constraints.maxHeight,
                                )
                              : _buildFormView(
                                  key: const ValueKey('form'),
                                  minHeight: constraints.maxHeight,
                                  state: state,
                                ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroBanner({
    required double minHeight,
    required bool showBackButton,
  }) {
    final heroHeight = (minHeight * 0.38).clamp(200.0, 320.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showBackButton)
          Align(
            alignment: Alignment.centerLeft,
            child: EmeraldBubbleIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              color: ShodashaTheme.inkOf(context),
              onPressed: () => _switchMode(VendorAuthMode.welcome),
            ),
          )
        else
          const SizedBox(height: 8),
        SizedBox(
          height: heroHeight,
          width: double.infinity,
          child: Image.asset(
            'assets/logo.png',
            width: double.infinity,
            fit: BoxFit.contain,
          ),
        ),
      ],
    );
  }

  Widget _buildWelcomeView({Key? key, required double minHeight}) {
    return ConstrainedBox(
      key: key,
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeroBanner(minHeight: minHeight, showBackButton: false),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    vendorStringsHi['appName']!,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Manage daily routes, jars, and cash collections',
                    style: TextStyle(
                      fontSize: 28,
                      height: 1.18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const _WelcomePromiseRow(
                    icon: Icons.route_outlined,
                    text: "Today's route & OTP doorstep handover",
                  ),
                  const SizedBox(height: 12),
                  const _WelcomePromiseRow(
                    icon: Icons.payments_outlined,
                    text: 'Instant jar & cash collection tracking',
                  ),
                  const SizedBox(height: 12),
                  const _WelcomePromiseRow(
                    icon: Icons.two_wheeler_outlined,
                    text: 'Fleet rider & customer management',
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppGradientButton(
                  label: vendorStringsHi['loginGo']!,
                  onTap: () => _switchMode(VendorAuthMode.signIn),
                ),
                const SizedBox(height: 10),
                Center(
                  child: TextButton(
                    onPressed: _openSupport,
                    child: Text(
                      'Need help? Contact Admin',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.successInkOf(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormView({
    Key? key,
    required double minHeight,
    required _AuthViewState state,
  }) {
    final c = widget.controller;
    final busy = state == _AuthViewState.submitting;
    final wait = c.rateLimitSecondsRemaining;
    final rateLocked = state == _AuthViewState.rateLocked;

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeroBanner(minHeight: minHeight, showBackButton: true),
              const SizedBox(height: 16),
              Text(
                vendorStringsHi['loginTitle']!,
                style: TextStyle(
                  fontSize: 26,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                vendorStringsHi['loginSubtitle']!,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.4,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
              const SizedBox(height: 28),
              _label(vendorStringsHi['phoneLabel']!),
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
                style: TextStyle(
                  fontSize: 16,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: ShodashaTheme.inkOf(context),
                ),
                decoration: _decoration(
                  hint: vendorStringsHi['phoneHint']!,
                  prefix: _phonePrefix(),
                ),
                onChanged: (_) => c.clearError(),
                onFieldSubmitted: (_) => _codeFocus.requestFocus(),
                validator: (v) => isValidIndianPhone(v ?? '')
                    ? null
                    : vendorStringsHi['phoneError'],
              ),
              const SizedBox(height: AppSpacing.lg),
              _label(vendorStringsHi['codeLabel']!),
              TextFormField(
                controller: _code,
                focusNode: _codeFocus,
                enabled: !busy && !rateLocked,
                obscureText: _obscure,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                maxLength: 32,
                style: TextStyle(
                  fontSize: 16,
                  color: ShodashaTheme.inkOf(context),
                ),
                decoration: _decoration(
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
                      color: ShodashaTheme.mutedOf(context),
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
                  child: Text(
                    'Need help? Contact Admin',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ),
                ),
              ),
              if (c.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.xs),
                _errorPanel(c.errorMessage!, wait: wait),
              ],
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: vendorStringsHi['loginGo']!,
                kind: AppButtonKind.primary,
                busy: busy,
                busyLabel: vendorStringsHi['loggingIn']!,
                onPressed: (busy || rateLocked) ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
      );

  InputDecoration _decoration({
    required String hint,
    IconData? icon,
    Widget? prefix,
    Widget? suffix,
  }) {
    final muted = ShodashaTheme.mutedOf(context);
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(fontSize: 14, color: muted),
      counterText: '',
      prefixIcon: prefix ??
          (icon == null
              ? null
              : Icon(icon, size: 20, color: muted)),
      suffixIcon: suffix,
      filled: true,
      fillColor: ShodashaTheme.surfaceOf(context),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }

  Widget _phonePrefix() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '+91',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(width: 8),
          VerticalDivider(
            width: 1,
            thickness: 1,
            indent: 14,
            endIndent: 14,
            color: ShodashaTheme.borderOf(context),
          ),
        ],
      ),
    );
  }

  Widget _errorPanel(String message, {required int wait}) {
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          border: Border.all(
            color: dangerInk.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: dangerInk,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: dangerInk,
                    ),
                  ),
                  if (wait > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        wait >= 60
                            ? 'Try again in ${(wait ~/ 60).toString().padLeft(2, '0')}:${(wait % 60).toString().padLeft(2, '0')}'
                            : 'Try again in $wait seconds',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: dangerInk,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomePromiseRow extends StatelessWidget {
  const _WelcomePromiseRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: ShodashaTheme.successInkOf(context)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
        ),
      ],
    );
  }
}
