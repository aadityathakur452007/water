import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

enum AppBannerTone { offline, stale, success }

/// Quiet inline state strip on a calm neutral surface with a semantic Dew icon
/// bead and `48dp` retry affordance.
class AppBanner extends StatelessWidget {
  const AppBanner({
    super.key,
    required this.tone,
    required this.title,
    this.message,
    this.onRetry,
    this.retryLabel = 'Retry',
  });

  factory AppBanner.offline({
    Key? key,
    String? message,
    VoidCallback? onRetry,
  }) =>
      AppBanner(
        key: key,
        tone: AppBannerTone.offline,
        title: "You're offline",
        message: message ?? 'Check your connection and try again.',
        onRetry: onRetry,
      );

  factory AppBanner.stale({
    Key? key,
    String? message,
    VoidCallback? onRetry,
  }) =>
      AppBanner(
        key: key,
        tone: AppBannerTone.stale,
        title: 'Showing last update',
        message: message ?? 'Refresh to see the latest.',
        onRetry: onRetry,
        retryLabel: 'Refresh',
      );

  factory AppBanner.success({Key? key, String? message}) => AppBanner(
        key: key,
        tone: AppBannerTone.success,
        title: 'Back online',
        message: message ?? 'You are connected again.',
      );

  final AppBannerTone tone;
  final String title;
  final String? message;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final (beadTone, icon, actionColor) = switch (tone) {
      AppBannerTone.offline => (
          AppGlassTone.red,
          AppIcons.cloudOff,
          ShodashaTheme.danger,
        ),
      AppBannerTone.stale => (
          AppGlassTone.blue,
          AppIcons.history,
          ShodashaTheme.blueDark,
        ),
      AppBannerTone.success => (
          AppGlassTone.green,
          AppIcons.check,
          ShodashaTheme.greenDark,
        ),
    };
    final beadSpec = AppGlassToneSpec.of(beadTone);

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.sm,
          AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: ShodashaTheme.surface,
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          border: Border.all(color: ShodashaTheme.border),
          boxShadow: ShodashaTheme.subtleCardShadow,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              height: 30,
              child: DewBeadSurface(
                tone: beadTone,
                shape: BoxShape.circle,
                shadowEnabled: false,
                child: Center(
                  child: AppIcon(
                    icon,
                    size: 15,
                    color: beadSpec.foreground,
                    shadows: beadSpec.inkShadow != null
                        ? [beadSpec.inkShadow!]
                        : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  if (message != null && message!.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      message!,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        fontWeight: FontWeight.w400,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onRetry != null)
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: actionColor,
                  minimumSize: const Size(
                    ShodashaTheme.minTarget,
                    ShodashaTheme.minTarget,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                ),
                child: Text(retryLabel),
              ),
          ],
        ),
      ),
    );
  }
}
