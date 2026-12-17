import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

/// Button intent across Shodasha apps.
enum AppButtonKind { money, primary, secondary, danger, ghost }

/// Shared CTA: 48dp minimum, visible busy/disabled, Dew 5-layer beads for
/// semantic actions, white Dew bead for secondary, and `140ms` press sink.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
    this.height = 50,
    this.skyBlue = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final IconData? icon;
  final bool busy;
  final bool expand;
  final double height;
  final bool skyBlue;

  @override
  Widget build(BuildContext context) {
    final buttonHeight = height < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : height;
    final interactive = !busy && onPressed != null;
    final activeVisual = busy || onPressed != null;

    if (kind == AppButtonKind.ghost) {
      return Semantics(
        button: true,
        enabled: interactive,
        label: label,
        value: busy ? 'Busy' : null,
        child: ExcludeSemantics(
          child: _PressSinkWrap(
            enabled: interactive,
            builder: (context, pressed) => SizedBox(
              width: expand ? double.infinity : null,
              height: buttonHeight,
              child: TextButton(
                onPressed: interactive
                    ? () {
                        HapticFeedback.lightImpact();
                        onPressed!();
                      }
                    : null,
                style: TextButton.styleFrom(
                  foregroundColor: ShodashaTheme.blue,
                  disabledForegroundColor: ShodashaTheme.muted,
                  minimumSize: Size(ShodashaTheme.minTarget, buttonHeight),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: _ButtonRowContent(
                  label: label,
                  icon: icon,
                  busy: busy,
                  foreground:
                      activeVisual ? ShodashaTheme.blue : ShodashaTheme.muted,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final tone = switch (kind) {
      AppButtonKind.money => skyBlue ? AppGlassTone.blue : AppGlassTone.green,
      AppButtonKind.primary => AppGlassTone.blue,
      AppButtonKind.danger => AppGlassTone.red,
      AppButtonKind.secondary => AppGlassTone.white,
      AppButtonKind.ghost => AppGlassTone.white,
    };
    final spec = AppGlassToneSpec.of(tone);
    final inkShadows =
        activeVisual && spec.inkShadow != null ? [spec.inkShadow!] : null;

    return Semantics(
      button: true,
      enabled: interactive,
      label: label,
      value: busy ? 'Busy' : null,
      child: ExcludeSemantics(
        child: _PressSinkWrap(
          enabled: interactive,
          onTap: interactive
              ? () {
                  HapticFeedback.lightImpact();
                  onPressed!();
                }
              : null,
          builder: (context, pressed) => ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: ShodashaTheme.minTarget,
              minHeight: buttonHeight,
            ),
            child: SizedBox(
              width: expand ? double.infinity : null,
              height: buttonHeight,
              child: DewBeadSurface(
                tone: tone,
                borderRadius: BorderRadius.circular(14),
                pressed: pressed,
                enabled: activeVisual,
                shadowEnabled: kind != AppButtonKind.secondary,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: _ButtonRowContent(
                  label: label,
                  icon: icon,
                  busy: busy,
                  foreground: spec.foreground,
                  shadows: inkShadows,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ButtonRowContent extends StatelessWidget {
  const _ButtonRowContent({
    required this.label,
    required this.icon,
    required this.busy,
    required this.foreground,
    this.shadows,
  });

  final String label;
  final IconData? icon;
  final bool busy;
  final Color foreground;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy) ...[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: foreground,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
        ] else if (icon != null) ...[
          AppIcon(icon!, size: 18, color: foreground, shadows: shadows),
          const SizedBox(width: AppSpacing.sm),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: foreground,
              shadows: shadows,
            ),
          ),
        ),
      ],
    );
  }
}

class _PressSinkWrap extends StatefulWidget {
  const _PressSinkWrap({
    required this.enabled,
    required this.builder,
    this.onTap,
  });

  final bool enabled;
  final Widget Function(BuildContext context, bool pressed) builder;
  final VoidCallback? onTap;

  @override
  State<_PressSinkWrap> createState() => _PressSinkWrapState();
}

class _PressSinkWrapState extends State<_PressSinkWrap> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled
          ? (_) => setState(() => _pressed = true)
          : null,
      onPointerUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      onPointerCancel: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? 0.97 : 1.0,
          duration: reduceMotion ? Duration.zero : AppMotion.press,
          curve: AppMotion.spring,
          child: widget.builder(context, _pressed),
        ),
      ),
    );
  }
}
