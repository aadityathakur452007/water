import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

enum AppBannerTone { offline, stale, success }

/// Elevated inline state strip with subtle status-tinted wash, leading Dew +
/// Liquid Glass icon bead, and tactile liquid-glass pill action (`48dp` target).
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final (beadTone, icon, actionColor, wash, lineColor) = switch (tone) {
      AppBannerTone.offline => (
          AppGlassTone.red,
          AppIcons.cloudOff,
          ShodashaTheme.danger,
          const Color(0xFFFEF7F7),
          ShodashaTheme.danger.withValues(alpha: 0.22),
        ),
      AppBannerTone.stale => (
          AppGlassTone.blue,
          AppIcons.history,
          ShodashaTheme.blueDark,
          const Color(0xFFF3F9FE),
          ShodashaTheme.blue.withValues(alpha: 0.22),
        ),
      AppBannerTone.success => (
          AppGlassTone.green,
          AppIcons.check,
          ShodashaTheme.greenDark,
          const Color(0xFFF3FCF6),
          ShodashaTheme.green.withValues(alpha: 0.24),
        ),
    };
    final beadSpec = AppGlassToneSpec.of(beadTone);
    final pillRadius = BorderRadius.circular(999);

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
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [ShodashaTheme.surface, wash],
          ),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          border: Border.all(color: lineColor),
          boxShadow: ShodashaTheme.subtleCardShadow,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: DewBeadSurface(
                tone: beadTone,
                shape: BoxShape.circle,
                shadowEnabled: false,
                child: GlassSurface(
                  borderRadius: kGlassCapsule,
                  labelled: false,
                  finish: kPureClearLiquidFinish,
                  child: Center(
                    child: AppIcon(
                      icon,
                      size: 16,
                      color: beadSpec.foreground,
                      shadows: beadSpec.inkShadow != null
                          ? [beadSpec.inkShadow!]
                          : null,
                    ),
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
            if (onRetry != null) ...[
              const SizedBox(width: AppSpacing.xs),
              AppPressWrap(
                enabled: true,
                scale: 0.96,
                hoverScale: 1.04,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onRetry!();
                },
                stateBuilder: (context, pressed, hovered) => ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  child: Center(
                    child: DewBeadSurface(
                      tone: AppGlassTone.white,
                      borderRadius: pillRadius,
                      pressed: pressed,
                      hovered: hovered,
                      shadowEnabled: false,
                      borderColorOverride: lineColor,
                      child: GlassSurface(
                        borderRadius: pillRadius,
                        labelled: false,
                        finish: kSecondaryGlassFinish,
                        ripple: reduceMotion ? null : kShodashaButtonRipple,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AppIcon(
                                AppIcons.sync,
                                size: 14,
                                color: actionColor,
                                gradient: isShodashaBrandBlue(actionColor)
                                    ? ShodashaTheme.blueIconGradient
                                    : null,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                retryLabel,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: actionColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
