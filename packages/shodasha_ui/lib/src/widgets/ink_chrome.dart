import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_flow.dart';

/// Light Paper Ink chrome container (`#FDFDFD`, 9% black ring, subtle pooled
/// bottom shade, neutral shadow, zero gloss/glow).
class InkSurface extends StatelessWidget {
  const InkSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.padding,
    this.lifted = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: lifted ? InkColors.paperLifted : InkColors.paper,
        borderRadius: borderRadius,
        border: Border.all(color: InkColors.ring, width: 1),
        boxShadow: InkColors.paperShadow,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                InkColors.innerTopLight,
                Color(0x00FFFFFF),
                InkColors.innerBottomShade,
              ],
              stops: [0.0, 0.25, 1.0],
            ),
          ),
          child: content,
        ),
      ),
    );
  }
}

/// Option descriptor for [InkSegmentedBar].
@immutable
class InkSegmentOption<T> {
  const InkSegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.iconColor,
    this.count,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final int? count;
}

/// Unified Paper Ink segmented filter rail with a single sliding selection
/// highlight (`AppMotion.spring`), constant font weight, `48dp` targets, and
/// optional [DewFlow] counts.
class InkSegmentedBar<T> extends StatelessWidget {
  const InkSegmentedBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<InkSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    final reduce = MediaQuery.disableAnimationsOf(context);
    final selectedIdx = math.max(
      0,
      options.indexWhere((o) => o.value == selected),
    );
    final count = options.length;
    final dur = reduce ? Duration.zero : AppMotion.normal;

    return InkSurface(
      borderRadius: BorderRadius.circular(14),
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: ShodashaTheme.minTarget,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slotW = constraints.maxWidth / count;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: dur,
                  curve: AppMotion.spring,
                  left: slotW * selectedIdx,
                  top: 0,
                  bottom: 0,
                  width: slotW,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ShodashaTheme.bg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: InkColors.ring),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0D0F172A),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < count; i++)
                      Expanded(
                        child: _InkSegmentButton<T>(
                          option: options[i],
                          isSelected: i == selectedIdx,
                          duration: dur,
                          onTap: () {
                            if (options[i].value != selected) {
                              HapticFeedback.selectionClick();
                              onSelected(options[i].value);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _InkSegmentButton<T> extends StatefulWidget {
  const _InkSegmentButton({
    required this.option,
    required this.isSelected,
    required this.duration,
    required this.onTap,
  });

  final InkSegmentOption<T> option;
  final bool isSelected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  State<_InkSegmentButton<T>> createState() => _InkSegmentButtonState<T>();
}

class _InkSegmentButtonState<T> extends State<_InkSegmentButton<T>> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final opt = widget.option;
    final textColor =
        widget.isSelected ? InkColors.inkPrimary : InkColors.inkMuted;
    final iconColor = opt.iconColor ??
        (widget.isSelected ? ShodashaTheme.blue : InkColors.inkMuted);

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: opt.count != null ? '${opt.label}, ${opt.count}' : opt.label,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedScale(
              scale: _pressed && !reduce ? 0.97 : 1.0,
              duration: reduce ? Duration.zero : AppMotion.press,
              curve: AppMotion.spring,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (opt.icon != null) ...[
                          AppIcon(opt.icon!, size: 15, color: iconColor),
                          const SizedBox(width: 5),
                        ],
                        AnimatedDefaultTextStyle(
                          duration: widget.duration,
                          curve: AppMotion.easeOut,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                            height: 1.15,
                          ),
                          child: Text(opt.label, maxLines: 1),
                        ),
                        if (opt.count != null) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: widget.isSelected
                                  ? ShodashaTheme.blueTint
                                  : InkColors.paperLifted,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: DewFlow(
                              value: opt.count!,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: widget.isSelected
                                    ? ShodashaTheme.blueDark
                                    : InkColors.inkMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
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

/// Option for [showInkPopover] / [InkMenuButton] with vivid per-row icon hue.
@immutable
class InkMenuOption<T> {
  const InkMenuOption({
    required this.value,
    required this.label,
    required this.icon,
    this.iconColor = InkHues.blue,
    this.subtitle,
    this.selected = false,
    this.destructive = false,
  });

  final T value;
  final String label;
  final IconData icon;
  final Color iconColor;
  final String? subtitle;
  final bool selected;
  final bool destructive;
}

/// Opens a trigger-anchored Paper Ink popover menu that pours out of its trigger
/// (`scale 0.95 -> 1.0`, `160ms` `AppMotion.spring` in, `90ms` `easeOut` out).
Future<T?> showInkPopover<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<InkMenuOption<T>> options,
  double width = 236,
}) async {
  final renderBox = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final overlayBox =
      Overlay.maybeOf(context, rootOverlay: true)?.context.findRenderObject()
          as RenderBox?;
  if (renderBox == null || overlayBox == null) return null;

  final topLeft =
      renderBox.localToGlobal(Offset.zero, ancestor: overlayBox);
  final anchorSize = renderBox.size;
  final screenSize = overlayBox.size;
  const edgePad = 16.0;
  final effectiveWidth = math.min(width, screenSize.width - edgePad * 2);
  final left = (topLeft.dx + anchorSize.width - effectiveWidth)
      .clamp(edgePad, screenSize.width - effectiveWidth - edgePad);
  final openBelow = topLeft.dy + anchorSize.height + 260 < screenSize.height;
  final top = openBelow
      ? topLeft.dy + anchorSize.height + 8
      : math.max(edgePad, topLeft.dy - 8 - math.min(280.0, options.length * 52.0 + 12));

  final reduce = MediaQuery.disableAnimationsOf(context);

  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: const Color(0x140F172A),
      barrierLabel: 'Dismiss menu',
      transitionDuration: reduce ? Duration.zero : AppMotion.toastIn,
      reverseTransitionDuration: reduce ? Duration.zero : AppMotion.toastOut,
      pageBuilder: (_, _, _) => const SizedBox.shrink(),
      transitionsBuilder: (routeCtx, animation, _, _) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.spring,
          reverseCurve: AppMotion.easeOut,
        );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: effectiveWidth,
              child: FadeTransition(
                opacity: curved,
                child: ScaleTransition(
                  alignment:
                      openBelow ? Alignment.topRight : Alignment.bottomRight,
                  scale: reduce
                      ? const AlwaysStoppedAnimation<double>(1.0)
                      : Tween<double>(begin: 0.95, end: 1.0).animate(curved),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkSurface(
                      borderRadius: BorderRadius.circular(14),
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < options.length; i++)
                            _InkMenuRow<T>(
                              option: options[i],
                              onTap: () =>
                                  Navigator.of(routeCtx).pop(options[i].value),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _InkMenuRow<T> extends StatefulWidget {
  const _InkMenuRow({required this.option, required this.onTap});

  final InkMenuOption<T> option;
  final VoidCallback onTap;

  @override
  State<_InkMenuRow<T>> createState() => _InkMenuRowState<T>();
}

class _InkMenuRowState<T> extends State<_InkMenuRow<T>> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final opt = widget.option;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final labelColor =
        opt.destructive ? ShodashaTheme.danger : InkColors.inkPrimary;
    final iconColor = opt.destructive ? ShodashaTheme.danger : opt.iconColor;

    return Semantics(
      button: true,
      selected: opt.selected,
      label: opt.label,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onTap();
            },
            child: AnimatedScale(
              scale: _pressed && !reduce ? 0.97 : 1.0,
              duration: reduce ? Duration.zero : AppMotion.press,
              curve: AppMotion.spring,
              child: Container(
                constraints: const BoxConstraints(minHeight: ShodashaTheme.minTarget),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: opt.selected || _pressed
                      ? InkColors.paperLifted
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    AppIcon(opt.icon, size: 18, color: iconColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            opt.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: labelColor,
                            ),
                          ),
                          if (opt.subtitle != null &&
                              opt.subtitle!.isNotEmpty)
                            Text(
                              opt.subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w400,
                                color: InkColors.inkMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (opt.selected)
                      const AppIcon(
                        AppIcons.check,
                        size: 16,
                        color: ShodashaTheme.blue,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Trigger button opening an [InkMenuOption] popover anchored to itself.
class InkMenuButton<T> extends StatefulWidget {
  const InkMenuButton({
    super.key,
    required this.options,
    required this.onSelected,
    this.icon = AppIcons.more,
    this.tooltip = 'More options',
    this.iconColor = InkColors.inkPrimary,
    this.label,
  });

  final List<InkMenuOption<T>> options;
  final ValueChanged<T> onSelected;
  final IconData icon;
  final String tooltip;
  final Color iconColor;
  final String? label;

  @override
  State<InkMenuButton<T>> createState() => _InkMenuButtonState<T>();
}

class _InkMenuButtonState<T> extends State<InkMenuButton<T>> {
  final GlobalKey _anchorKey = GlobalKey();
  bool _pressed = false;

  Future<void> _open() async {
    HapticFeedback.selectionClick();
    final picked = await showInkPopover<T>(
      context: context,
      anchorKey: _anchorKey,
      options: widget.options,
    );
    if (picked != null && mounted) {
      widget.onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.tooltip,
          child: Listener(
            onPointerDown: (_) => setState(() => _pressed = true),
            onPointerUp: (_) => setState(() => _pressed = false),
            onPointerCancel: (_) => setState(() => _pressed = false),
            child: GestureDetector(
              key: _anchorKey,
              behavior: HitTestBehavior.opaque,
              onTap: _open,
              child: AnimatedScale(
                scale: _pressed && !reduce ? 0.97 : 1.0,
                duration: reduce ? Duration.zero : AppMotion.press,
                curve: AppMotion.spring,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  child: InkSurface(
                    borderRadius: BorderRadius.circular(12),
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.label != null ? 12 : 0,
                    ),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(widget.icon, size: 19, color: widget.iconColor),
                          if (widget.label != null) ...[
                            const SizedBox(width: 6),
                            Text(
                              widget.label!,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: InkColors.inkPrimary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const AppIcon(
                              AppIcons.chevronDown,
                              size: 15,
                              color: InkColors.inkMuted,
                            ),
                          ],
                        ],
                      ),
                    ),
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
