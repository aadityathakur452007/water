import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'ambient_water_hero.dart';

/// Wraps the root application subtree so Light <-> Dark theme changes run as a
/// coordinated [AnimatedTheme] crossfade paired with an interruptible radial
/// luminance wave emanating from the tapped toggle's exact focal point
/// (Apple fluid response + Emil custom `Cubic(0.23, 1, 0.32, 1)` ease-out).
class ShodashaThemeTransitionScope extends StatefulWidget {
  const ShodashaThemeTransitionScope({super.key, required this.child});

  final Widget child;

  @override
  State<ShodashaThemeTransitionScope> createState() =>
      _ShodashaThemeTransitionScopeState();
}

class _ShodashaThemeTransitionScopeState
    extends State<ShodashaThemeTransitionScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final CurvedAnimation _waveAnim = CurvedAnimation(
    parent: _waveCtrl,
    curve: AppMotion.easeOut,
  );

  int _seenRevision = 0;
  Offset? _origin;
  bool _targetDark = false;

  @override
  void initState() {
    super.initState();
    _seenRevision = ShodashaThemeController.instance.changeRevision;
    ShodashaThemeController.instance.addListener(_onThemeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _targetDark = ShodashaTheme.isDark(context);
  }

  @override
  void dispose() {
    ShodashaThemeController.instance.removeListener(_onThemeChanged);
    _waveAnim.dispose();
    _waveCtrl.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    final ctrl = ShodashaThemeController.instance;
    if (ctrl.changeRevision == _seenRevision) return;
    _seenRevision = ctrl.changeRevision;
    if (!mounted) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _waveCtrl.value = 0.0;
      return;
    }
    _origin = ctrl.lastOrigin;
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    _targetDark = switch (ctrl.mode) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platformDark,
    };
    // Interruptible: restart seamlessly even if user reverses mid-flight.
    _waveCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return AnimatedTheme(
      data: Theme.of(context),
      duration: reduce ? Duration.zero : const Duration(milliseconds: 280),
      curve: AppMotion.easeOut,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _waveAnim,
                builder: (context, _) {
                  if (!_waveCtrl.isAnimating || _waveCtrl.value == 0.0) {
                    return const SizedBox.shrink();
                  }
                  return CustomPaint(
                    painter: _ThemeLuminanceWavePainter(
                      progress: _waveAnim.value,
                      origin: _origin,
                      toDark: _targetDark,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeLuminanceWavePainter extends CustomPainter {
  const _ThemeLuminanceWavePainter({
    required this.progress,
    required this.origin,
    required this.toDark,
  });

  final double progress;
  final Offset? origin;
  final bool toDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0 || progress >= 1.0) return;
    final focal = origin ?? Offset(size.width * 0.5, size.height * 0.25);
    final corners = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ];
    final maxRadius = corners.fold<double>(
      0.0,
      (best, corner) => math.max(best, (corner - focal).distance),
    );
    final radius = math.max(24.0, maxRadius * progress);
    final fadeOut = (1.0 - progress).clamp(0.0, 1.0);

    final rimColor = toDark
        ? ShodashaTheme.blueBright.withValues(alpha: 0.24 * fadeOut)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.42 * fadeOut);
    final coreTint = toDark
        ? ShodashaTheme.bgDark.withValues(alpha: 0.14 * fadeOut)
        : ShodashaTheme.skyWash.withValues(alpha: 0.18 * fadeOut);

    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.transparent,
          coreTint,
          rimColor,
          Colors.transparent,
        ],
        stops: const [0.0, 0.72, 0.92, 1.0],
      ).createShader(Rect.fromCircle(center: focal, radius: radius));

    canvas.drawCircle(focal, radius, paint);
  }

  @override
  bool shouldRepaint(_ThemeLuminanceWavePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.origin != origin ||
      oldDelegate.toDark != toDark;
}

/// Tactile 3-option appearance selector (`Auto`, `Light`, `Dark`) emitting its
/// tap origin so the Light <-> Dark wave originates under the user's finger.
class ShodashaThemeSelector extends StatelessWidget {
  const ShodashaThemeSelector({super.key});

  static const _options = <(ThemeMode, String, IconData)>[
    (ThemeMode.system, 'Auto', Icons.brightness_auto_rounded),
    (ThemeMode.light, 'Light', Icons.light_mode_rounded),
    (ThemeMode.dark, 'Dark', Icons.dark_mode_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: ShodashaThemeController.instance,
      builder: (context, _) {
        final active = ShodashaThemeController.instance.mode;
        return LayeredGlassSurface(
          borderRadius: AppGrid.rCard,
          accentGlow: false,
          padding: const EdgeInsets.all(AppGrid.x2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                    size: 20,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                  const SizedBox(width: AppGrid.x1),
                  Expanded(
                    child: Text(
                      'Appearance',
                      style: ShodashaType.bodyBoldOf(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppGrid.iconGap),
              Text(
                'Switch between Light, Dark, or follow your phone setting.',
                style: ShodashaType.microOf(context),
              ),
              const SizedBox(height: AppGrid.x2),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: isDark
                      ? ShodashaTheme.bgDark.withValues(alpha: 0.7)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(AppGrid.rInner),
                  border: Border.all(color: ShodashaTheme.borderOf(context)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      for (final (mode, label, icon) in _options)
                        Expanded(
                          child: _ThemePillOption(
                            label: label,
                            icon: icon,
                            selected: active == mode,
                            reduceMotion: reduce,
                            onTap: (origin) {
                              HapticFeedback.selectionClick();
                              ShodashaThemeController.instance.setMode(
                                mode,
                                origin: origin,
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ThemePillOption extends StatefulWidget {
  const _ThemePillOption({
    required this.label,
    required this.icon,
    required this.selected,
    required this.reduceMotion,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool reduceMotion;
  final ValueChanged<Offset> onTap;

  @override
  State<_ThemePillOption> createState() => _ThemePillOptionState();
}

class _ThemePillOptionState extends State<_ThemePillOption> {
  bool _pressed = false;

  void _trigger(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? Offset.zero
        : box.localToGlobal(box.size.center(Offset.zero));
    widget.onTap(origin);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final selectedBg = isDark
        ? ShodashaTheme.blueBright.withValues(alpha: 0.24)
        : Colors.white;
    final selectedFg = isDark
        ? ShodashaTheme.inkDark
        : ShodashaTheme.blueDark;
    final unselectedFg = ShodashaTheme.mutedOf(context);
    final duration = widget.reduceMotion ? Duration.zero : AppMotion.normal;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: '${widget.label} theme',
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _trigger(context),
            child: AnimatedScale(
              scale: _pressed && !widget.reduceMotion ? 0.96 : 1.0,
              duration: widget.reduceMotion ? Duration.zero : AppMotion.press,
              curve: AppMotion.spring,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.easeOut,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppGrid.x1,
                    vertical: AppGrid.x1,
                  ),
                  decoration: BoxDecoration(
                    color: widget.selected ? selectedBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: widget.selected
                        ? Border.all(
                            color: isDark
                                ? ShodashaTheme.blueBright.withValues(
                                    alpha: 0.55,
                                  )
                                : ShodashaTheme.border,
                          )
                        : null,
                    boxShadow: widget.selected && !isDark
                        ? ShodashaTheme.subtleCardShadow
                        : null,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        widget.icon,
                        size: 18,
                        color: widget.selected ? selectedFg : unselectedFg,
                      ),
                      const SizedBox(height: AppGrid.iconGap),
                      Text(
                        widget.label,
                        textAlign: TextAlign.center,
                        style: ShodashaType.micro.copyWith(
                          color: widget.selected ? selectedFg : unselectedFg,
                          fontWeight: widget.selected
                              ? FontWeight.w700
                              : FontWeight.w600,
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
    );
  }
}
