// Rider welcome & sign-in screen.
// Full-viewport sky-water liquid-glass editorial layout with explicit state machine.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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

class _LoginScreenState extends State<LoginScreen> {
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
  Timer? _rateTimer;

  _AuthViewState get _viewState {
    if (_mode == RiderAuthMode.welcome) return _AuthViewState.welcome;
    if (_submitting) return _AuthViewState.submitting;
    if (_rateLimitSecondsRemaining > 0) return _AuthViewState.rateLocked;
    return _AuthViewState.form;
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode ?? RiderAuthMode.welcome;
    _errorMessage = widget.initialNotice;
  }

  int get _rateLimitSecondsRemaining {
    final until = _rateLimitUntil;
    if (until == null) return 0;
    final ms = until.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  void _startRateTimer() {
    _rateTimer?.cancel();
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_rateLimitSecondsRemaining <= 0) {
        t.cancel();
      }
      setState(() {});
    });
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
    _rateTimer?.cancel();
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
      await widget.api.loginRider(
        phone: rawPhone,
        name: name,
        code: code,
      );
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
            final wait =
                (serverWait > gradual ? serverWait : gradual).clamp(60, 1800);
            _rateLimitUntil = DateTime.now().add(Duration(seconds: wait));
            _startRateTimer();
            _errorMessage = 'Too many attempts — please wait before trying again';
          } else if (e is ApiException) {
            _errorMessage = e.message.isNotEmpty
                ? e.message
                : 'Sign-in failed. Please check your details and try again.';
          } else {
            _errorMessage = 'Could not sign in right now. Please try again.';
          }
        });
      }
    }
  }

  Future<void> _openHelp() async {
    const supportPhone = '+91 93021 90067';
    final digits = supportPhone.replaceAll(RegExp(r'\D'), '');
    final call = Uri(scheme: 'tel', path: digits);
    final whatsapp = Uri.parse(
      'https://wa.me/$digits?text=Hello%2C%20I%20need%20help%20logging%20into%20Shodasha%20Rider',
    );
    await showAppSheet<void>(
      context: context,
      builder: (ctx) => AppSheet(
        title: 'Need your sign-in code?',
        onClose: () => Navigator.of(ctx).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your 6-digit sign-in code is created by your vendor. '
              'Ask your vendor for your code, or contact Shodasha support for help.',
              style: TextStyle(
                fontSize: 14.5,
                height: 1.45,
                color: ShodashaTheme.inkSecondaryOf(ctx),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppGradientButton(
              label: 'Call Support',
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
  Widget build(BuildContext context) {
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final state = _viewState;

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 300),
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
                                  minHeight: constraints.maxHeight,
                                )
                              : _buildFormView(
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
            child: SkyBubbleIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              color: ShodashaTheme.inkOf(context),
              onPressed: () => _switchMode(RiderAuthMode.welcome),
            ),
          )
        else
          const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: heroHeight,
          child: Image.asset(
            'assets/logo.png',
            width: double.infinity,
            fit: BoxFit.contain,
          ),
        ),
      ],
    );
  }

  Widget _buildWelcomeView({required double minHeight}) {
    return ConstrainedBox(
      key: const ValueKey('rider_welcome'),
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeroBanner(minHeight: minHeight, showBackButton: false),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shodasha Rider',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Deliver pure water, every morning',
                  style: TextStyle(
                    fontSize: 28,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 20),
                const _WelcomePromiseRow(
                  icon: Icons.route_outlined,
                  title: "Today's stops & route",
                  subtitle: 'Clear pending and completed sequence',
                ),
                const SizedBox(height: 10),
                const _WelcomePromiseRow(
                  icon: Icons.water_drop_outlined,
                  title: 'Cash & empty jar tracking',
                  subtitle: 'Zero confusion between plans and COD',
                ),
                const SizedBox(height: 10),
                const _WelcomePromiseRow(
                  icon: Icons.verified_user_outlined,
                  title: 'Instant customer OTP',
                  subtitle: 'Confirm doorstep handover in seconds',
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppGradientButton(
                  label: 'Login',
                  onTap: () => _switchMode(RiderAuthMode.signIn),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: _openHelp,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: ShodashaTheme.blueAccentOf(context),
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
              ],
            ),
          ],
        ),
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeroBanner(minHeight: minHeight, showBackButton: true),
            const SizedBox(height: 16),
            Text(
              'Sign in to Rider',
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
              'Enter your name, mobile number, and vendor code',
              style: TextStyle(
                fontSize: 14.5,
                height: 1.4,
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
            const SizedBox(height: 20),
            Form(
              key: _formKey,
              autovalidateMode: _attemptedSubmit
                  ? AutovalidateMode.onUserInteraction
                  : AutovalidateMode.disabled,
              child: AutofillGroup(
                onDisposeAction: AutofillContextAction.cancel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _label('Your Name'),
                    TextFormField(
                      controller: _nameController,
                      enabled: !busy && !rateLocked,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                      style: TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.inkOf(context),
                      ),
                      decoration: _decoration(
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
                    _label('Mobile Number'),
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
                      style: TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: _decoration(
                        hint: '10-digit registered number',
                        prefix: _phonePrefix(),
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
                    _label('Sign-in Code'),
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
                      style: TextStyle(
                        fontSize: 16,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: _decoration(
                        hint: '6-digit code from your vendor',
                        icon: Icons.lock_outline_rounded,
                        suffix: IconButton(
                          onPressed: busy
                              ? null
                              : () =>
                                  setState(() => _obscureCode = !_obscureCode),
                          tooltip: _obscureCode ? 'Show code' : 'Hide code',
                          icon: Icon(
                            _obscureCode
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 20,
                            color: ShodashaTheme.mutedOf(context),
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
                          foregroundColor: ShodashaTheme.blueAccentOf(context),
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
                          ? _errorPanel(_errorMessage!, wait: wait)
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppGradientButton(
                      label: rateLocked
                          ? 'Wait ${(wait ~/ 60).toString().padLeft(2, '0')}:${(wait % 60).toString().padLeft(2, '0')}'
                          : 'Start Delivery Shift',
                      icon: Icons.two_wheeler_rounded,
                      busy: busy,
                      busyLabel: 'Starting shift…',
                      enabled: !busy && !rateLocked,
                      onTap: (busy || rateLocked) ? null : _submit,
                    ),
                  ],
                ),
              ),
            ),
          ],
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
    final borderColor = ShodashaTheme.borderOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final danger = ShodashaTheme.dangerInkOf(context);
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
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(
          color: ShodashaTheme.blueAccentOf(context),
          width: 2,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: danger, width: 2),
      ),
      errorStyle: const TextStyle(fontSize: 12, height: 1.35),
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
            color: dangerInk.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: dangerInk,
              size: 18,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: TextStyle(
                      color: dangerInk,
                      fontSize: 13,
                      height: 1.4,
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
                          color: dangerInk,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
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
  const _WelcomePromiseRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 18,
            color: ShodashaTheme.blueAccentOf(context),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
