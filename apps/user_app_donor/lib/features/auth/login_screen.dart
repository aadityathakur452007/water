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
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart'
    show DraftDebouncer, FormDraftStore;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../legal/privacy_policy_screen.dart';
import 'auth_api_impl.dart';
import 'auth_controller.dart';

enum AuthMode { welcome, signIn, create, inviteOtp }

class DonorLoginScreen extends StatefulWidget {
  const DonorLoginScreen({
    super.key,
    required this.controller,
    this.notice,
    this.initialMode,
    this.contextPrompt,
    this.onBackToGuest,
  });

  final AuthController controller;
  final String? notice;
  final AuthMode? initialMode;
  final String? contextPrompt;
  final VoidCallback? onBackToGuest;

  @override
  State<DonorLoginScreen> createState() => _DonorLoginScreenState();
}

class _DonorLoginScreenState extends State<DonorLoginScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _referrerPhone = TextEditingController();
  final _passwordFocus = FocusNode();

  late final AnimationController _shakeCtrl;
  late AuthMode _mode;
  bool _showPassword = false;
  bool _submitting = false;
  bool _attemptedSubmit = false;
  bool _inviteOtpSent = false;
  String? _localNotice;
  Timer? _rateTimer;

  final _draft = DraftDebouncer();
  static const _draftId = 'customer.auth';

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
    _name.addListener(_onDraftInput);
    _phone.addListener(_onInputChanged);
    _referrerPhone.addListener(_onDraftInput);
    _password.addListener(_onInputChanged);
    if (_auth.rateLimitSecondsRemaining > 0) _startRateTimer();
    _restoreDraft();
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    if (_name.text.isEmpty && (saved['name']?.toString().isNotEmpty ?? false)) {
      _name.text = saved['name'].toString();
    }
    if (_phone.text.isEmpty &&
        (saved['phone']?.toString().isNotEmpty ?? false)) {
      _phone.text = saved['phone'].toString();
    }
    if (_referrerPhone.text.isEmpty &&
        (saved['referrer_phone']?.toString().isNotEmpty ?? false)) {
      _referrerPhone.text = saved['referrer_phone'].toString();
    }
  }

  void _onDraftInput() {
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'name': _name.text,
          'phone': _phone.text,
          'referrer_phone': _referrerPhone.text,
        }),
      );
    });
  }

  void _onInputChanged() {
    _onDraftInput();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _draft.dispose();
    _rateTimer?.cancel();
    _shakeCtrl.dispose();
    _name.removeListener(_onDraftInput);
    _phone.removeListener(_onInputChanged);
    _referrerPhone.removeListener(_onDraftInput);
    _password.removeListener(_onInputChanged);
    _name.dispose();
    _phone.dispose();
    _otp.dispose();
    _password.dispose();
    _referrerPhone.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _startRateTimer() {
    _rateTimer?.cancel();
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_auth.rateLimitSecondsRemaining <= 0) {
        timer.cancel();
      }
      setState(() {});
    });
  }

  void _switchMode(AuthMode mode) {
    if (_submitting) return;
    _auth.clearError();
    setState(() {
      _mode = mode;
      _attemptedSubmit = false;
      _inviteOtpSent = false;
      _otp.clear();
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

    if (_mode == AuthMode.inviteOtp && !_inviteOtpSent) {
      final masked = await _auth.requestInviteOtp(rawPhone: _phone.text);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        if (masked != null) {
          _inviteOtpSent = true;
          _localNotice = 'Enter the 6-digit OTP sent to $masked.';
        }
      });
      if (_auth.rateLimitSecondsRemaining > 0) _startRateTimer();
      return;
    }

    final ok = switch (_mode) {
      AuthMode.signIn => await _auth.login(
        rawPhone: _phone.text,
        password: _password.text,
      ),
      AuthMode.create => await _auth.register(
        name: _name.text,
        rawPhone: _phone.text,
        password: _password.text,
        referrerPhone: _referrerPhone.text,
      ),
      AuthMode.inviteOtp => await _auth.verifyInviteOtp(
        rawPhone: _phone.text,
        code: _otp.text,
        name: _name.text,
        password: _password.text,
      ),
      AuthMode.welcome => false,
    };
    if (!mounted) return;

    if (ok) {
      unawaited(FormDraftStore.clear(_draftId));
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
    if (_auth.rateLimitSecondsRemaining > 0) _startRateTimer();
  }

  Future<void> _openForgotPasswordSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final phoneCtrl = TextEditingController(text: _phone.text.trim());
    bool sending = false;
    String? msg;
    bool isError = false;
    await showAppSheet<void>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) => AppSheet(
          title: 'Reset password',
          onClose: () => Navigator.of(sheetCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Enter your registered mobile number. Your assigned vendor or Shodasha support will share a 24-hour temporary password.',
                style: TextStyle(
                  fontSize: 13,
                  color: ShodashaTheme.mutedOf(sheetCtx),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumber],
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Mobile number',
                  hintText: '9876543210',
                ),
              ),
              if (msg != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  msg!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isError
                        ? ShodashaTheme.dangerInkOf(sheetCtx)
                        : ShodashaTheme.successInkOf(sheetCtx),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: 'Request reset',
                kind: AppButtonKind.primary,
                busy: sending,
                busyLabel: 'Sending…',
                onPressed: sending
                    ? null
                    : () async {
                        final norm = normalizeIndianPhone(phoneCtrl.text);
                        if (norm == null) {
                          setSheet(() {
                            isError = true;
                            msg = authStrings['phoneError'];
                          });
                          return;
                        }
                        final api = _auth.rawAuthApi;
                        if (api is! ApiBackedAuthApi) {
                          setSheet(() {
                            isError = false;
                            msg =
                                'Request sent. Your vendor or support will contact you.';
                          });
                          return;
                        }
                        setSheet(() {
                          sending = true;
                          msg = null;
                        });
                        try {
                          final res = await api.requestAssistedReset(norm);
                          setSheet(() {
                            sending = false;
                            isError = false;
                            msg = res;
                          });
                        } catch (_) {
                          setSheet(() {
                            sending = false;
                            isError = true;
                            msg = 'Could not send request. Please try again.';
                          });
                        }
                      },
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  _openSupport();
                },
                child: const Text('Or contact support'),
              ),
            ],
          ),
        ),
      ),
    );
    phoneCtrl.dispose();
  }

  Future<void> _openSupport() async {
    final digits = kSupportPhone.replaceAll(RegExp(r'\D'), '');
    final call = Uri(scheme: 'tel', path: digits);
    final whatsapp = Uri.parse('https://wa.me/$digits');
    await showAppDialog<void>(
      context: context,
      title: 'Forgot password?',
      message:
          'For your safety, password resets are handled by Shodasha support. '
          'Call or WhatsApp us and we will verify your account and set a new '
          'password.',
      actions: [
        const AppDialogAction<void>(label: 'Close'),
        AppDialogAction<void>(
          label: 'WhatsApp',
          onPressed: () => unawaited(_launch(whatsapp)),
        ),
        AppDialogAction<void>(
          label: 'Call support',
          isDefault: true,
          onPressed: () => unawaited(_launch(call)),
        ),
      ],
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
    final isWelcome = _mode == AuthMode.welcome;
    final canSystemPop =
        isWelcome && widget.onBackToGuest == null && widget.notice == null;

    return PopScope(
      canPop: canSystemPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _submitting) return;
        if (_mode != AuthMode.welcome &&
            (widget.initialMode == null ||
                widget.initialMode == AuthMode.welcome)) {
          _switchMode(AuthMode.welcome);
          return;
        }
        if (widget.onBackToGuest != null) {
          widget.onBackToGuest!();
          return;
        }
        if (_mode != AuthMode.welcome) {
          _switchMode(AuthMode.welcome);
          return;
        }
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: ShodashaTheme.bgOf(context),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final minHeight = (constraints.maxHeight - viewInsets - 16).clamp(
                0.0,
                double.infinity,
              );
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.only(bottom: viewInsets + 16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeroBanner(
                        compact: !isWelcome,
                        reduceMotion: reduceMotion,
                      ),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: kMaxContentWidth,
                          ),
                          child: AnimatedSwitcher(
                            duration: Duration(
                              milliseconds: reduceMotion ? 0 : 320,
                            ),
                            switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                            switchOutCurve: Curves.easeOut,
                            transitionBuilder: (child, anim) {
                              if (reduceMotion) {
                                return FadeTransition(
                                  opacity: anim,
                                  child: child,
                                );
                              }
                              final offset = Tween<Offset>(
                                begin: const Offset(0, 0.045),
                                end: Offset.zero,
                              ).animate(anim);
                              return FadeTransition(
                                opacity: anim,
                                child: SlideTransition(
                                  position: offset,
                                  child: child,
                                ),
                              );
                            },
                            child: isWelcome
                                ? KeyedSubtree(
                                    key: const ValueKey('auth-welcome'),
                                    child: _buildWelcomeView(),
                                  )
                                : KeyedSubtree(
                                    key: const ValueKey('auth-form'),
                                    child: _buildFormView(),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeroBanner({
    required bool compact,
    required bool reduceMotion,
  }) {
    final bgColor = ShodashaTheme.bgOf(context);
    final isDark = ShodashaTheme.isDark(context);
    final screenH = MediaQuery.sizeOf(context).height;
    final topPad = MediaQuery.paddingOf(context).top;
    final welcomeHeight = (screenH * 0.45).clamp(260.0, 420.0);
    final compactHeight = 96.0 + topPad;
    final targetHeight = compact ? compactHeight : welcomeHeight;

    return AnimatedContainer(
      duration: Duration(milliseconds: reduceMotion ? 0 : 340),
      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
      height: targetHeight,
      width: double.infinity,
      color: bgColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/delivery_hero.webp',
            fit: BoxFit.cover,
            alignment: compact
                ? const Alignment(0, -0.35)
                : const Alignment(0, -0.12),
          ),
          if (isDark)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x52081629), Color(0x00081629)],
                  stops: [0.0, 0.36],
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: compact ? targetHeight * 0.55 : targetHeight * 0.34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bgColor.withValues(alpha: 0.0),
                    bgColor.withValues(alpha: 0.72),
                    bgColor,
                  ],
                  stops: const [0.0, 0.62, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomeView() {
    final accentColor = ShodashaTheme.blueAccentOf(context);
    final inkColor = ShodashaTheme.inkOf(context);
    final mutedColor = ShodashaTheme.mutedOf(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppGrid.page,
        AppGrid.x1,
        AppGrid.page,
        AppGrid.x2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.notice != null) ...[
            _banner(widget.notice!, tone: _BannerTone.warning),
            const SizedBox(height: AppSpacing.md),
          ],
          if (widget.contextPrompt != null) ...[
            _banner(widget.contextPrompt!, tone: _BannerTone.info),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_localNotice != null) ...[
            _banner(_localNotice!, tone: _BannerTone.info),
            const SizedBox(height: AppSpacing.md),
          ],
          Text(
            'Shodasha · 20L Delivery',
            style: ShodashaType.micro.copyWith(color: accentColor),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Pure 20L water, delivered each morning',
            style: ShodashaType.titleOf(context).copyWith(
              fontSize: 22,
              height: 1.18,
              color: inkColor,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const _WelcomePromiseRow(
            icon: Icons.wb_sunny_outlined,
            title: 'Morning doorstep delivery',
            subtitle: '7 AM – 12 PM across your neighborhood route',
          ),
          const SizedBox(height: AppSpacing.md),
          const _WelcomePromiseRow(
            icon: Icons.verified_outlined,
            title: 'Sealed RO + UV purification',
            subtitle: 'Tested daily before morning dispatch',
          ),
          const SizedBox(height: AppSpacing.md),
          const _WelcomePromiseRow(
            icon: Icons.payments_outlined,
            title: '₹0 upfront jar deposit',
            subtitle: 'Pay cash on delivery or monthly postpaid',
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Sign in',
            kind: AppButtonKind.primary,
            onPressed: () => _switchMode(AuthMode.signIn),
          ),
          const SizedBox(height: 12),
          AppButton(
            label: 'Create account',
            kind: AppButtonKind.secondary,
            onPressed: () => _switchMode(AuthMode.create),
          ),
          const SizedBox(height: AppGrid.x1),
          Center(
            child: TextButton(
              onPressed: () => _switchMode(AuthMode.inviteOtp),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                'Have a family invite? Sign in with OTP',
                textAlign: TextAlign.center,
                style: ShodashaType.bodyBoldOf(context).copyWith(
                  fontSize: 13.5,
                  color: accentColor,
                ),
              ),
            ),
          ),
          if (widget.onBackToGuest != null)
            Center(
              child: TextButton(
                onPressed: widget.onBackToGuest,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                child: Text(
                  'Explore app as guest',
                  textAlign: TextAlign.center,
                  style: ShodashaType.microOf(context).copyWith(
                    fontSize: 13,
                    color: mutedColor,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 4),
          Center(
            child: InkWell(
              onTap: () => PrivacyPolicyScreen.open(context),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text.rich(
                  TextSpan(
                    text: 'By continuing, you agree to our ',
                    style: ShodashaType.micro.copyWith(color: mutedColor),
                    children: [
                      TextSpan(
                        text: 'Terms & Privacy Policy',
                        style: ShodashaType.micro.copyWith(
                          fontWeight: FontWeight.w600,
                          color: accentColor,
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
    );
  }

  Widget _buildFormView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.notice != null)
          _banner(widget.notice!, tone: _BannerTone.warning),
        if (widget.contextPrompt != null)
          _banner(widget.contextPrompt!, tone: _BannerTone.info),
        if (_localNotice != null)
          _banner(_localNotice!, tone: _BannerTone.info),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppGrid.page,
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
    );
  }

  Widget _formBody() {
    final create = _mode == AuthMode.create;
    final invite = _mode == AuthMode.inviteOtp;
    final needsProfileAndPassword = create || (invite && _inviteOtpSent);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final title = invite
        ? 'Accept family invite'
        : (create ? authStrings['createTitle']! : authStrings['signInTitle']!);
    final subtitle = invite
        ? (_inviteOtpSent
              ? 'Enter the OTP, your name, and set a password to continue.'
              : 'Enter the mobile number your household Head invited.')
        : (create
              ? authStrings['createSubtitle']!
              : authStrings['signInSubtitle']!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: ink,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: muted,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (needsProfileAndPassword) ...[
          _label(authStrings['nameLabel']!),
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
            style: TextStyle(fontSize: 15, color: ink),
            decoration: _decoration(
              hint: authStrings['nameHint']!,
              icon: Icons.person_outline,
            ).copyWith(counterText: ''),
            validator: (value) =>
                isValidUserName(value ?? '') ? null : authStrings['nameError'],
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        _label(authStrings['phoneLabel']!),
        TextFormField(
          controller: _phone,
          enabled:
              !_submitting &&
              !(invite && _inviteOtpSent) &&
              _auth.rateLimitSecondsRemaining <= 0,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.telephoneNumber],
          style: TextStyle(fontSize: 15, color: ink),
          decoration: _decoration(
            hint: authStrings['phoneHint']!,
            prefix: _phonePrefix(),
          ),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(10),
          ],
          validator: (value) => isValidIndianPhone(value ?? '')
              ? null
              : authStrings['phoneError'],
        ),
        if (invite && _inviteOtpSent) ...[
          const SizedBox(height: AppSpacing.md),
          _label('6-digit OTP'),
          TextFormField(
            controller: _otp,
            enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: TextStyle(
              fontSize: 15,
              color: ink,
              letterSpacing: 3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            decoration: _decoration(
              hint: '123456',
              icon: Icons.sms_outlined,
            ).copyWith(counterText: ''),
            validator: (value) => (value ?? '').trim().length >= 4
                ? null
                : 'Enter the 6-digit OTP',
          ),
        ],
        if (!invite || _inviteOtpSent) ...[
          const SizedBox(height: AppSpacing.md),
          _label(authStrings['passwordLabel']!),
          TextFormField(
            controller: _password,
            focusNode: _passwordFocus,
            enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
            obscureText: !_showPassword,
            textInputAction: TextInputAction.done,
            autofillHints: [
              needsProfileAndPassword
                  ? AutofillHints.newPassword
                  : AutofillHints.password,
            ],
            style: TextStyle(fontSize: 15, color: ink),
            decoration:
                _decoration(
                  hint: authStrings['passwordHint']!,
                  icon: Icons.lock_outline,
                  suffix: _visibilityToggle(
                    visible: _showPassword,
                    onTap: () => setState(() => _showPassword = !_showPassword),
                  ),
                ).copyWith(
                  errorStyle: needsProfileAndPassword
                      ? const TextStyle(height: 0, fontSize: 0)
                      : null,
                ),
            onFieldSubmitted: (_) => _submit(),
            validator: (value) {
              if (needsProfileAndPassword) {
                return isValidPassword(value ?? '') ? null : '';
              }
              return (value ?? '').isEmpty
                  ? authStrings['passwordRequired']
                  : null;
            },
          ),
          if (needsProfileAndPassword) ...[
            const SizedBox(height: 8),
            _buildPasswordStrength(),
          ],
          if (create) ...[
            const SizedBox(height: AppSpacing.md),
            _label("Friend's mobile (optional · ₹30 reward for them)"),
            TextFormField(
              controller: _referrerPhone,
              enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              style: TextStyle(fontSize: 15, color: ink),
              decoration: _decoration(
                hint: '10-digit mobile if referred',
                prefix: _phonePrefix(),
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(10),
              ],
              onFieldSubmitted: (_) => _submit(),
              validator: (value) {
                final raw = (value ?? '').trim();
                if (raw.isEmpty) return null;
                return isValidIndianPhone(raw)
                    ? null
                    : authStrings['phoneError'];
              },
            ),
          ],
        ],
        const SizedBox(height: AppSpacing.sm),
        if (!create && !invite)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _submitting ? null : _openForgotPasswordSheet,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 6),
                minimumSize: const Size(48, 48),
              ),
              child: const Text(
                'Forgot password?',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.blue,
                ),
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        _errorPanel(),
        _PrimaryGradientButton(
          label: invite
              ? (_inviteOtpSent ? 'Verify & Continue' : 'Send OTP')
              : (create ? authStrings['createGo']! : authStrings['signInGo']!),
          busy: _submitting,
          onPressed: _auth.rateLimitSecondsRemaining > 0 ? null : _submit,
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton(
            onPressed: _submitting
                ? null
                : () => _switchMode(
                    invite
                        ? AuthMode.signIn
                        : (create ? AuthMode.signIn : AuthMode.create),
                  ),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(
              invite
                  ? 'Sign in with password instead'
                  : (create
                        ? authStrings['alreadyHere']!
                        : authStrings['newHere']!),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blue,
              ),
            ),
          ),
        ),
        if (!invite)
          Center(
            child: TextButton(
              onPressed: _submitting
                  ? null
                  : () => _switchMode(AuthMode.inviteOtp),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text(
                'Have a family invite? Sign in with phone OTP',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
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
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text.rich(
                  TextSpan(
                    text: 'By creating an account, you agree to ',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                    children: [
                      TextSpan(
                        text: 'Terms & Privacy Policy',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.blueAccentOf(context),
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
    final border = ShodashaTheme.borderOf(context);
    final surface = ShodashaTheme.surfaceOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);

    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(fontSize: 14, color: muted),
      prefixIcon:
          prefix ??
          (icon == null
              ? null
              : Icon(icon, size: 18, color: muted)),
      suffixIcon: suffix,
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: BorderSide(color: accent, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.danger, width: 1.8),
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
              fontWeight: FontWeight.w700,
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
        color: ShodashaTheme.mutedOf(context),
      ),
    );
  }

  Widget _errorPanel() {
    final message = _auth.errorMessage;
    if (message == null) return const SizedBox.shrink();
    final wait = _auth.rateLimitSecondsRemaining;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: ShodashaTheme.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          border: Border.all(
            color: ShodashaTheme.danger.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.error_outline,
              size: 18,
              color: ShodashaTheme.danger,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: ShodashaTheme.danger,
                    ),
                  ),
                  if (wait > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        wait >= 60
                            ? 'Try again in ${(wait ~/ 60).toString().padLeft(2, '0')}:${(wait % 60).toString().padLeft(2, '0')}'
                            : 'Try again in $wait seconds',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.danger,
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
    final isDark = ShodashaTheme.isDark(context);
    final tint = warning
        ? ShodashaTheme.warningInkOf(context)
        : ShodashaTheme.blueAccentOf(context);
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
          color: warning
              ? ShodashaTheme.warningTintOf(context)
              : ShodashaTheme.softBlueTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          border: Border.all(
            color: warning
                ? (isDark
                      ? const Color(0x66FACC15)
                      : ShodashaTheme.solarBorder)
                : tint.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              warning ? Icons.info_outline : Icons.check_circle_outline,
              size: 18,
              color: tint,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: tint,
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

class _PrimaryGradientButton extends StatelessWidget {
  const _PrimaryGradientButton({
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return AppButton(
      label: label,
      kind: AppButtonKind.primary,
      busy: busy,
      busyLabel: 'Signing in…',
      onPressed: onPressed,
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
    final surface = ShodashaTheme.surfaceOf(context);
    final border = ShodashaTheme.borderOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          child: Icon(icon, size: 18, color: accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: ShodashaType.bodyBoldOf(context).copyWith(color: ink),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: ShodashaType.micro.copyWith(color: muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
