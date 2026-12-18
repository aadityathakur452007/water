import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/shodasha_theme.dart';
import 'app_button.dart';
import 'app_gradient_button.dart';
import 'app_icon.dart';
import 'app_sheet.dart';
import 'app_toast.dart';

/// Shared sign-in chrome for the customer, vendor, and rider apps: welcome
/// layout, field label/decoration, `+91` phone prefix, rate-limit error
/// panel, 1s rate-limit ticker, and the support help sheet. Auth APIs,
/// mode enums, validators, and submit closures stay in each app.

/// Periodic 1s ticker that rebuilds once per second while [isLocked]
/// returns true. Call [startRateTimer] when a rate limit becomes active;
/// the timer cancels itself on expiry and in [dispose].
mixin RateLimitTicker<T extends StatefulWidget> on State<T> {
  Timer? _rateTimer;

  void startRateTimer(bool Function() isLocked) {
    _rateTimer?.cancel();
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (!isLocked()) t.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _rateTimer?.cancel();
    super.dispose();
  }
}

/// Scroll shell shared by auth screens: safe area, keyboard-aware scroll
/// view, full-height constraint, centered content cap, and the
/// welcome<->form [AnimatedSwitcher] (`220ms` ease-out). [builder] receives
/// the shell's min height and returns the active view already keyed
/// (`ValueKey('welcome')` / `ValueKey('form')`).
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.builder,
    this.topSafeArea = true,
    this.bottomExtra = 0,
    this.subtractInsetsFromMinHeight = false,
  });

  final Widget Function(BuildContext context, double minHeight) builder;
  final bool topSafeArea;
  final double bottomExtra;
  final bool subtractInsetsFromMinHeight;

  @override
  Widget build(BuildContext context) {
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      top: topSafeArea,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final minHeight = subtractInsetsFromMinHeight
              ? (constraints.maxHeight - viewInsets - bottomExtra).clamp(
                  0.0,
                  double.infinity,
                )
              : constraints.maxHeight;
          return SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.only(bottom: viewInsets + bottomExtra),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                  child: AnimatedSwitcher(
                    duration:
                        reduceMotion ? Duration.zero : AppMotion.normal,
                    switchInCurve: AppMotion.easeOut,
                    switchOutCurve: AppMotion.easeOut,
                    child: builder(context, minHeight),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Full-height welcome layout: [top] (hero + headline + promises) pinned
/// above [bottom] actions in the thumb zone.
class AuthWelcomeView extends StatelessWidget {
  const AuthWelcomeView({
    super.key,
    required this.minHeight,
    required this.top,
    required this.bottom,
    this.padding = const EdgeInsets.fromLTRB(24, 12, 24, 16),
  });

  final double minHeight;
  final Widget top;
  final Widget bottom;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [top, bottom],
        ),
      ),
    );
  }
}

/// Brand-mark hero used by vendor/rider welcome screens: logo slot at
/// `36%` of the viewport height, clamped `200..290dp`.
Widget authLogoHero(double minHeight, {String asset = 'assets/logo.png'}) {
  final heroHeight = (minHeight * 0.36).clamp(200.0, 290.0).toDouble();
  return SizedBox(
    height: heroHeight,
    width: double.infinity,
    child: Image.asset(asset, width: double.infinity, fit: BoxFit.contain),
  );
}

/// Eyebrow + headline block of the welcome view.
class AuthWelcomeHeader extends StatelessWidget {
  const AuthWelcomeHeader({
    super.key,
    required this.eyebrow,
    required this.headline,
    this.eyebrowColor = ShodashaTheme.blueDark,
  });

  final String eyebrow;
  final String headline;
  final Color eyebrowColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: eyebrowColor,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          headline,
          style: const TextStyle(
            fontSize: 28,
            height: 1.15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: ShodashaTheme.ink,
          ),
        ),
      ],
    );
  }
}

/// One welcome promise row: icon plus either a single line ([subtitle]
/// null, [title] is the line) or a title/subtitle pair.
class AuthPromiseRow extends StatelessWidget {
  const AuthPromiseRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor = ShodashaTheme.blueDark,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppIcon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: subtitle == null
              ? Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.inkSecondary,
                  ),
                )
              : Column(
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
                      subtitle!,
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

/// Form field label above an auth input.
class AuthFieldLabel extends StatelessWidget {
  const AuthFieldLabel(this.text, {super.key, this.weight = FontWeight.w600});

  final String text;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: weight,
          color: ShodashaTheme.ink,
        ),
      ),
    );
  }
}

/// Shared auth input decoration: filled surface, full border set with a
/// `2px` focused ring, hidden counter. [fillColor]/[borderRadius] keep the
/// per-app field look (customer fields sit on `bg` with the larger radius).
InputDecoration authFieldDecoration({
  required String hint,
  IconData? icon,
  Widget? prefix,
  Widget? suffix,
  Color fillColor = ShodashaTheme.surface,
  double borderRadius = ShodashaTheme.radiusSm,
}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(borderRadius),
    borderSide: const BorderSide(color: ShodashaTheme.border),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: 14, color: ShodashaTheme.muted),
    counterText: '',
    prefixIcon: prefix ??
        (icon == null
            ? null
            : Icon(icon, size: 20, color: ShodashaTheme.muted)),
    suffixIcon: suffix,
    filled: true,
    fillColor: fillColor,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: border,
    enabledBorder: border,
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      borderSide: const BorderSide(color: ShodashaTheme.blue, width: 2),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      borderSide: const BorderSide(color: ShodashaTheme.danger),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      borderSide: const BorderSide(color: ShodashaTheme.danger, width: 2),
    ),
    errorStyle: const TextStyle(fontSize: 12, height: 1.35),
  );
}

/// `+91` prefix with divider for Indian mobile fields.
class AuthPhonePrefix extends StatelessWidget {
  const AuthPhonePrefix({super.key, this.weight = FontWeight.w600});

  final FontWeight weight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '+91',
            style: TextStyle(
              fontWeight: weight,
              fontSize: 14,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(width: 8),
          const VerticalDivider(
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
}

/// Danger error banner with tabular rate-limit countdown. Renders nothing
/// when [message] is null.
class AuthErrorPanel extends StatelessWidget {
  const AuthErrorPanel({super.key, required this.message, this.wait = 0});

  final String? message;
  final int wait;

  @override
  Widget build(BuildContext context) {
    final msg = message;
    if (msg == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTint,
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          border: Border.all(
            color: ShodashaTheme.danger.withValues(alpha: 0.28),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: ShodashaTheme.danger,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    msg,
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
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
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
}

Future<void> _launchAuthUrl(BuildContext context, Uri uri) async {
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } else if (context.mounted) {
    showAppToast(context, 'Could not open this link', tone: AppToastTone.error);
  }
}

/// Shared "need help signing in" sheet: body copy plus Call (primary pill)
/// and WhatsApp (secondary) actions pinned in the sheet footer.
Future<void> showAuthSupportSheet(
  BuildContext context, {
  required String title,
  required String body,
  required String phone,
  String? whatsappText,
  String callLabel = 'Call support',
  String whatsappLabel = 'Message on WhatsApp',
  IconData callIcon = AppIcons.phone,
  IconData whatsappIcon = AppIcons.chat,
}) async {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  final call = Uri(scheme: 'tel', path: digits);
  final whatsapp = Uri.parse(
    'https://wa.me/$digits'
    '${whatsappText == null ? '' : '?text=${Uri.encodeComponent(whatsappText)}'}',
  );
  await showAppSheet<void>(
    context: context,
    builder: (ctx) => AppSheet(
      title: title,
      onClose: () => Navigator.of(ctx).pop(),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppGradientButton(
            label: callLabel,
            icon: callIcon,
            onTap: () async {
              Navigator.of(ctx).pop();
              await _launchAuthUrl(context, call);
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: whatsappLabel,
            kind: AppButtonKind.secondary,
            icon: whatsappIcon,
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _launchAuthUrl(context, whatsapp);
            },
          ),
        ],
      ),
      child: Text(
        body,
        style: const TextStyle(
          fontSize: 14.5,
          height: 1.45,
          color: ShodashaTheme.inkSecondary,
        ),
      ),
    ),
  );
}
