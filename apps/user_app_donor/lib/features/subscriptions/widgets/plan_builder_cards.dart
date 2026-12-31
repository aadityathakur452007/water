part of '../plan_builder_sheet.dart';

class _DoubleBezelCard extends StatelessWidget {
  const _DoubleBezelCard({
    required this.child,
    this.outerTint,
  });

  final Widget child;
  final Color? outerTint;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final effectiveOuter = outerTint ??
        (isDark ? ShodashaTheme.surfaceDark : const Color(0xFFF1F5F9));
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: effectiveOuter,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: ShodashaTheme.glassBorderTopOf(context),
          width: 1,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ShodashaTheme.surfaceElevatedOf(context),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: ShodashaTheme.borderOf(context)),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blueAccentOf(context).withValues(alpha: 0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

class _SkuOptionCard extends StatelessWidget {
  const _SkuOptionCard({
    required this.title,
    required this.price,
    required this.selected,
    required this.reduceMotion,
    required this.onTap,
  });

  final String title;
  final String price;
  final bool selected;
  final bool reduceMotion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: _kEaseOut,
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? ShodashaTheme.softBlueTintOf(context)
              : ShodashaTheme.surfaceElevatedOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accent : ShodashaTheme.borderOf(context),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? accent : ShodashaTheme.inkOf(context),
                    ),
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: accent,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              price,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.mutedOf(context),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SemanticAlertCard extends StatelessWidget {
  const _SemanticAlertCard._({
    required this.isError,
    required this.message,
    this.title,
  });

  factory _SemanticAlertCard.error({required String message}) =>
      _SemanticAlertCard._(isError: true, message: message);

  factory _SemanticAlertCard.success({
    required String title,
    required String message,
  }) => _SemanticAlertCard._(isError: false, title: title, message: message);

  final bool isError;
  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final successInk = ShodashaTheme.successInkOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final gradientColors = isError
        ? (isDark
            ? [ShodashaTheme.dangerTintOf(context), ShodashaTheme.surfaceDark]
            : const [Color(0xFFFEF2F2), Color(0xFFFFFFFF)])
        : (isDark
            ? [ShodashaTheme.blueTintDark, ShodashaTheme.surfaceDark]
            : const [Color(0xFFE0F2FE), Color(0xFFFFFFFF)]);
    final borderColor = isError
        ? dangerInk.withValues(alpha: 0.35)
        : accent.withValues(alpha: 0.35);
    final iconBg = isError
        ? ShodashaTheme.dangerTintOf(context)
        : ShodashaTheme.successTintOf(context);
    final iconColor = isError ? dangerInk : successInk;
    final titleColor = isError ? dangerInk : ShodashaTheme.inkOf(context);
    final bodyColor = isError ? dangerInk : ShodashaTheme.mutedOf(context);
    final icon = isError
        ? Icons.error_outline_rounded
        : Icons.check_circle_rounded;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: (isError ? dangerInk : accent).withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null) ...[
                    Text(
                      title!,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      fontWeight: title == null
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: bodyColor,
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

class _SignedOutNote extends StatelessWidget {
  const _SignedOutNote({this.onSignIn});

  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: ShodashaTheme.surfaceOf(context),
      border: Border.all(color: ShodashaTheme.borderOf(context)),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
    ),
    child: Row(
      children: [
        Icon(Icons.lock_outline, size: 18, color: ShodashaTheme.mutedOf(context)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            subStrings['signedOutPlan']!,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
        ),
        if (onSignIn != null)
          TextButton(
            onPressed: onSignIn,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.blueAccentOf(context),
            ),
            child: const Text('Sign in'),
          ),
      ],
    ),
  );
}
