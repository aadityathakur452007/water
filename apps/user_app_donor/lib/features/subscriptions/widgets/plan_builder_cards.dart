part of '../plan_builder_sheet.dart';

class _DoubleBezelCard extends StatelessWidget {
  const _DoubleBezelCard({
    required this.child,
    this.outerTint = const Color(0xFFF1F5F9),
  });

  final Widget child;
  final Color outerTint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: outerTint.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.9),
          width: 1,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.06),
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
          color: selected ? const Color(0xFFEFF6FF) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? ShodashaTheme.blue : ShodashaTheme.border,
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
                      color: selected ? ShodashaTheme.blue : ShodashaTheme.ink,
                    ),
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: ShodashaTheme.blue,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              price,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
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
    final gradientColors = isError
        ? const [Color(0xFFFEF2F2), Color(0xFFFFFFFF)]
        : const [Color(0xFFE0F2FE), Color(0xFFFFFFFF)];
    final borderColor =
        isError ? const Color(0xFFFECACA) : const Color(0xFFBAE6FD);
    final iconBg =
        isError ? const Color(0xFFFEE2E2) : ShodashaTheme.greenTint;
    final iconColor =
        isError ? ShodashaTheme.danger : ShodashaTheme.greenDark;
    final titleColor = isError ? ShodashaTheme.danger : ShodashaTheme.ink;
    final bodyColor = isError ? ShodashaTheme.danger : ShodashaTheme.muted;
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
            color: (isError ? ShodashaTheme.danger : ShodashaTheme.blue)
                .withValues(alpha: 0.08),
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
                      fontWeight:
                          title == null ? FontWeight.w600 : FontWeight.w400,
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
      color: ShodashaTheme.surface,
      border: Border.all(color: ShodashaTheme.border),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
    ),
    child: Row(
      children: [
        const Icon(Icons.lock_outline, size: 18, color: ShodashaTheme.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            subStrings['signedOutPlan']!,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.ink,
            ),
          ),
        ),
        if (onSignIn != null)
          TextButton(
            onPressed: onSignIn,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.blue,
            ),
            child: const Text('Sign in'),
          ),
      ],
    ),
  );
}
