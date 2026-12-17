part of '../plan_builder_sheet.dart';

class _DoubleBezelCard extends StatelessWidget {
  const _DoubleBezelCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return InkSurface(
      padding: const EdgeInsets.all(14),
      borderRadius: BorderRadius.circular(17),
      child: child,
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
            : AppMotion.fast,
        curve: AppMotion.spring,
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: InkColors.paper,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? ShodashaTheme.blue : InkColors.ring,
            width: selected ? 1.5 : 1.0,
          ),
          boxShadow: selected ? ShodashaTheme.subtleCardShadow : null,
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
                  const AppIcon(
                    AppIcons.checkCircle,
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
  });

  factory _SemanticAlertCard.error({required String message}) =>
      _SemanticAlertCard._(isError: true, message: message);

  final bool isError;
  final String message;

  @override
  Widget build(BuildContext context) {
    return InkSurface(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: BorderRadius.circular(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DewBeadSurface(
            tone: isError ? AppGlassTone.red : AppGlassTone.green,
            shape: BoxShape.circle,
            padding: const EdgeInsets.all(7),
            shadowEnabled: false,
            child: AppIcon(
              isError ? AppIcons.error : AppIcons.check,
              size: 15,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: isError ? ShodashaTheme.danger : ShodashaTheme.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SignedOutNote extends StatelessWidget {
  const _SignedOutNote({this.onSignIn});

  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) => InkSurface(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        const AppIcon(AppIcons.lock, size: 18, color: InkHues.amber),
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
              minimumSize: const Size(48, ShodashaTheme.minTarget),
            ),
            child: const Text('Sign in'),
          ),
      ],
    ),
  );
}
