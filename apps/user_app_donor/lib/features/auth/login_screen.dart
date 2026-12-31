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
  });

  final AuthController controller;
  final String? notice;
  final AuthMode? initialMode;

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
              const Text(
                'Enter your registered mobile number. Your assigned vendor or Shodasha support will share a 24-hour temporary password.',
                style: TextStyle(fontSize: 13, color: ShodashaTheme.muted),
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
                        ? ShodashaTheme.danger
                        : ShodashaTheme.emeraldDark,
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
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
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
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(bottom: viewInsets + 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: kMaxContentWidth,
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                      switchOutCurve: Curves.easeOut,
                      child: _mode == AuthMode.welcome
                          ? KeyedSubtree(
                              key: const ValueKey('auth-welcome'),
                              child: _buildWelcomeView(minHeight: minHeight),
                            )
                          : KeyedSubtree(
                              key: const ValueKey('auth-form'),
                              child: _buildFormView(),
                            ),
                    ),
                  ),
                ),
              ),
            );
          },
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
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeroBanner(showBackButton: Navigator.of(context).canPop()),
              Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFFFFFFFF),
                      Color(0xFFEFF8FF),
                      Color(0xFFFFFFFF),
                    ],
                    stops: [0.0, 0.24, 0.72],
                  ),
                ),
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
                    const Text(
                      'Shodasha',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.blue,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Pure 20L water, delivered to your doorstep',
                      style: TextStyle(
                        fontSize: 28,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const _WelcomePromiseRow(
                      icon: Icons.wb_sunny_outlined,
                      title: 'Morning doorstep delivery',
                      subtitle: 'Fresh 20L jars every day',
                    ),
                    const SizedBox(height: 10),
                    const _WelcomePromiseRow(
                      icon: Icons.verified_outlined,
                      title: 'RO + UV purified',
                      subtitle: 'Sealed food-grade 20L jars',
                    ),
                    const SizedBox(height: 10),
                    const _WelcomePromiseRow(
                      icon: Icons.payments_outlined,
                      title: 'Cash on delivery',
                      subtitle: 'Transparent deposit on new jars',
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PrimaryGradientButton(
                  label: 'Login',
                  onPressed: () => _switchMode(AuthMode.signIn),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton(
                    onPressed: () => _switchMode(AuthMode.create),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: ShodashaTheme.blue,
                      side: const BorderSide(
                        color: ShodashaTheme.blue,
                        width: 1.5,
                      ),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                    child: const Text(
                      'Create an Account',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: () => _switchMode(AuthMode.inviteOtp),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: const Text(
                      'Have a family invite? Sign in with phone OTP',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.blue,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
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
        ],
      ),
    );
  }

  Widget _buildFormView() {
    return Column(
      children: [
        _buildHeroBanner(showBackButton: true),
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFFFFFFF), Color(0xFFEFF8FF), Color(0xFFFFFFFF)],
              stops: [0.0, 0.22, 0.65],
            ),
          ),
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
    final invite = _mode == AuthMode.inviteOtp;
    final needsProfileAndPassword = create || (invite && _inviteOtpSent);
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
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: ShodashaTheme.ink,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 14,
            height: 1.4,
            color: ShodashaTheme.muted,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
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
            style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
            decoration: _decoration(
              hint: authStrings['nameHint']!,
              icon: Icons.person_outline,
            ).copyWith(counterText: ''),
            validator: (value) =>
                isValidUserName(value ?? '') ? null : authStrings['nameError'],
          ),
          const SizedBox(height: AppSpacing.lg),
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
          style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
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
          const SizedBox(height: AppSpacing.lg),
          _label('6-digit OTP'),
          TextFormField(
            controller: _otp,
            enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(
              fontSize: 16,
              color: ShodashaTheme.ink,
              letterSpacing: 3,
              fontFeatures: [FontFeature.tabularFigures()],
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
          const SizedBox(height: AppSpacing.lg),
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
            style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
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
            const SizedBox(height: 10),
            _buildPasswordStrength(),
          ],
          if (create) ...[
            const SizedBox(height: AppSpacing.lg),
            _label("Friend's mobile (optional · ₹30 reward for them)"),
            TextFormField(
              controller: _referrerPhone,
              enabled: !_submitting && _auth.rateLimitSecondsRemaining <= 0,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontSize: 16, color: ShodashaTheme.ink),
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

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: ShodashaTheme.ink,
      ),
    ),
  );

  InputDecoration _decoration({
    required String hint,
    IconData? icon,
    Widget? prefix,
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 14, color: ShodashaTheme.muted),
      prefixIcon:
          prefix ??
          (icon == null
              ? null
              : Icon(icon, size: 20, color: ShodashaTheme.muted)),
      suffixIcon: suffix,
      filled: true,
      fillColor: ShodashaTheme.bg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        borderSide: const BorderSide(color: ShodashaTheme.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        borderSide: const BorderSide(color: ShodashaTheme.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        borderSide: const BorderSide(color: ShodashaTheme.blue, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        borderSide: const BorderSide(color: ShodashaTheme.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        borderSide: const BorderSide(color: ShodashaTheme.danger, width: 2),
      ),
      errorStyle: const TextStyle(fontSize: 12, height: 1.35),
    );
  }

  Widget _phonePrefix() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '+91',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: ShodashaTheme.ink,
            ),
          ),
          SizedBox(width: 8),
          VerticalDivider(
            width: 1,
            thickness: 1,
            indent: 14,
            endIndent: 14,
            color: ShodashaTheme.border,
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
        color: ShodashaTheme.muted,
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

class _PrimaryGradientButton extends StatefulWidget {
  const _PrimaryGradientButton({
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  State<_PrimaryGradientButton> createState() => _PrimaryGradientButtonState();
}

class _PrimaryGradientButtonState extends State<_PrimaryGradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = !widget.busy && widget.onPressed != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTap: enabled
          ? () {
              HapticFeedback.lightImpact();
              widget.onPressed!();
            }
          : null,
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.97 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: Container(
          width: double.infinity,
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: enabled || widget.busy
                ? const LinearGradient(
                    colors: [Color(0xFF0EA5E9), ShodashaTheme.blue],
                  )
                : null,
            color: enabled || widget.busy ? null : ShodashaTheme.border,
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: ShodashaTheme.blue.withValues(alpha: 0.28),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: widget.busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: enabled ? Colors.white : ShodashaTheme.muted,
                  ),
                ),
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
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 18, color: ShodashaTheme.blue),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: ShodashaTheme.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
