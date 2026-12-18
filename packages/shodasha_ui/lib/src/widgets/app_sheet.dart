import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_button.dart';
import 'app_icon.dart';
import 'app_icon_button.dart';
import 'liquid_glass.dart';

/// Smooth multi-step choreography container for modal sheets and flows:
/// `AnimatedSize` (`220ms` `AppMotion.spring`, `Alignment.topCenter`) paired
/// with a top-aligned `AnimatedSwitcher` (`220ms` in / `120ms` out) so steps
/// never snap height or overlap in the center while transitioning.
class AppStepContainer extends StatelessWidget {
  const AppStepContainer({
    super.key,
    required this.stepKey,
    required this.child,
    this.direction = 1,
  });

  final Object stepKey;
  final Widget child;
  final int direction;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : AppMotion.normal;
    final activeKey = ValueKey(stepKey);

    return AnimatedSize(
      duration: dur,
      curve: AppMotion.easeOut,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: AnimatedSwitcher(
        duration: dur,
        reverseDuration: dur,
        switchInCurve: AppMotion.easeOut,
        switchOutCurve: AppMotion.easeOut,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.hardEdge,
          children: [
            // Position exiting steps out of layout flow so AnimatedSize tracks
            // currentChild smoothly instead of holding maxHeight then collapsing.
            for (final prev in previousChildren)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(child: prev),
              ),
            if (currentChild != null) currentChild,
          ],
        ),
        transitionBuilder: (child, animation) {
          if (reduce || direction == 0) {
            return FadeTransition(opacity: animation, child: child);
          }
          final isEntering = child.key == activeKey;
          // Non-overlapping fade timing: exiting step clears in first 35%,
          // entering step fades/slides in across 30%..100%.
          final opacity = isEntering
              ? CurvedAnimation(
                  parent: animation,
                  curve: const Interval(0.30, 1.0, curve: Curves.easeOut),
                )
              : CurvedAnimation(
                  parent: animation,
                  curve: const Interval(0.65, 1.0, curve: Curves.easeIn),
                );
          final dx = (isEntering ? 0.06 : -0.06) * direction;
          return FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(dx, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(key: activeKey, child: child),
      ),
    );
  }
}

/// Smooth height + opacity reveal for conditional fields and inline errors.
class AppReveal extends StatelessWidget {
  const AppReveal({
    super.key,
    required this.visible,
    required this.child,
    this.duration = AppMotion.reveal,
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : duration;
    return AnimatedSize(
      duration: dur,
      curve: AppMotion.easeOut,
      alignment: Alignment.topCenter,
      child: visible
          ? AnimatedOpacity(
              opacity: 1.0,
              duration: dur,
              curve: AppMotion.easeOut,
              child: child,
            )
          : const SizedBox(width: double.infinity, height: 0),
    );
  }
}

/// Runs [onDispose] only after the enclosing sheet route finishes its exit
/// animation and unmounts from the overlay, preventing premature controller
/// disposal crashes.
class AppSheetDisposeScope extends StatefulWidget {
  const AppSheetDisposeScope({
    super.key,
    required this.onDispose,
    required this.child,
  });

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<AppSheetDisposeScope> createState() => _AppSheetDisposeScopeState();
}

class _AppSheetDisposeScopeState extends State<AppSheetDisposeScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Consistent sheet body: title row, scrollable content with [Scrollbar],
/// optional sticky footer (safe-area wrapped), keyboard `viewInsets` guard, and
/// smooth `AnimatedSwitcher`/`AnimatedSize` transitions for title & footer.
class AppSheet extends StatefulWidget {
  const AppSheet({
    super.key,
    required this.child,
    this.title,
    this.onClose,
    this.footer,
    this.showHandle = true,
    this.initialLarge = false,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.sm,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    this.controller,
  });

  final Widget child;
  final String? title;
  final VoidCallback? onClose;
  final Widget? footer;
  final bool showHandle;
  final bool initialLarge;
  final EdgeInsetsGeometry padding;
  final ScrollController? controller;

  @override
  State<AppSheet> createState() => _AppSheetState();
}

class _AppSheetState extends State<AppSheet> {
  ScrollController? _ownController;

  ScrollController get _effectiveController {
    if (widget.controller != null) return widget.controller!;
    return _ownController ??= ScrollController();
  }

  @override
  void dispose() {
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mqHeight = MediaQuery.sizeOf(context).height;
    final topPad = MediaQuery.viewPaddingOf(context).top;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = math.max(
      200.0,
      math.min(mqHeight * 0.9, mqHeight - keyboardInset - topPad - 16.0),
    );
    final minHeight = widget.initialLarge
        ? math.min(maxHeight, mqHeight * 0.56)
        : 0.0;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final scrollCtrl = _effectiveController;

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: minHeight,
          maxHeight: maxHeight,
        ),
        child: Material(
          type: MaterialType.canvas,
          color: ShodashaTheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(ShodashaTheme.radiusSheet),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.showHandle)
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(
                    top: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.muted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              if (widget.title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    AppSpacing.xs,
                    AppSpacing.sm,
                    0,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: AnimatedSwitcher(
                            duration: reduce ? Duration.zero : AppMotion.fast,
                            switchInCurve: AppMotion.easeOut,
                            switchOutCurve: AppMotion.easeOut,
                            layoutBuilder: (cur, prev) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [...prev, if (cur != null) cur],
                            ),
                            child: Align(
                              key: ValueKey(widget.title),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                widget.title!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(color: ShodashaTheme.ink),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.onClose != null)
                        AppIconButton(
                          icon: AppIcons.close,
                          tooltip: 'Close',
                          onPressed: widget.onClose,
                        ),
                    ],
                  ),
                ),
              Flexible(
                child: Scrollbar(
                  controller: scrollCtrl,
                  child: SingleChildScrollView(
                    controller: scrollCtrl,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: widget.padding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        widget.child,
                        if (widget.footer == null) const BottomPadding(minimum: 0),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.footer != null)
                AnimatedSize(
                  duration: reduce ? Duration.zero : AppMotion.normal,
                  curve: AppMotion.spring,
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: ShodashaTheme.surface,
                      border: Border(
                        top: BorderSide(color: ShodashaTheme.border),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.md,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        child: AnimatedSwitcher(
                          duration: reduce ? Duration.zero : AppMotion.fast,
                          switchInCurve: AppMotion.easeOut,
                          switchOutCurve: AppMotion.easeOut,
                          child: widget.footer,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a crisp Dew modal bottom sheet with spring route timing and automatic
/// pre-open keyboard unfocus.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = true,
  bool expandable = true,
  bool initialLarge = false,
  Color? barrierColor,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final reduce = MediaQuery.disableAnimationsOf(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    barrierColor: barrierColor,
    backgroundColor: ShodashaTheme.surface,
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle: AnimationStyle(
      duration: reduce ? Duration.zero : AppMotion.normal,
      reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 180),
      curve: AppMotion.spring,
      reverseCurve: AppMotion.easeOut,
    ),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(ShodashaTheme.radiusSheet),
      ),
    ),
    constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
    builder: builder,
  );
}

/// Action descriptor for [showAppDialog].
class AppDialogAction<T> {
  const AppDialogAction({
    required this.label,
    this.value,
    this.onPressed,
    this.isDefault = false,
    this.isDestructive = false,
  });

  final String label;
  final T? value;
  final VoidCallback? onPressed;
  final bool isDefault;
  final bool isDestructive;
}

/// Opens a clean Material [AlertDialog] styled with Dew tokens and spring timing.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,
  List<AppDialogAction<T>> actions = const [],
  bool barrierDismissible = true,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final reduce = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x660F172A),
    transitionDuration: reduce ? Duration.zero : AppMotion.toastIn,
    transitionBuilder: (ctx, anim, _, child) {
      if (reduce) return child;
      final curved = CurvedAnimation(
        parent: anim,
        curve: AppMotion.spring,
        reverseCurve: AppMotion.easeOut,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (ctx, _, _) => AlertDialog(
      backgroundColor: ShodashaTheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: ShodashaTheme.border),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: ShodashaTheme.ink,
        ),
      ),
      content: content ??
          (message != null
              ? Text(
                  message,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: ShodashaTheme.inkSecondary,
                  ),
                )
              : null),
      actions: [
        for (final a in actions)
          a.isDefault || a.isDestructive
              ? Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: AppButton(
                    label: a.label,
                    expand: false,
                    height: 48,
                    kind: a.isDestructive
                        ? AppButtonKind.danger
                        : AppButtonKind.primary,
                    onPressed: () {
                      a.onPressed?.call();
                      if (Navigator.of(ctx).canPop()) {
                        Navigator.of(ctx).pop(a.value);
                      }
                    },
                  ),
                )
              : TextButton(
                  onPressed: () {
                    a.onPressed?.call();
                    if (Navigator.of(ctx).canPop()) {
                      Navigator.of(ctx).pop(a.value);
                    }
                  },
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, ShodashaTheme.minTarget),
                    foregroundColor: ShodashaTheme.inkSecondary,
                    textStyle: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  child: Text(a.label),
                ),
      ],
    ),
  );
}

/// Compact two-action confirmation sheet built on [showAppSheet] + [AppSheet].
Future<bool?> showConfirmSheet({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) {
  return showAppSheet<bool>(
    context: context,
    expandable: false,
    builder: (ctx) => AppSheet(
      title: title,
      onClose: () => Navigator.of(ctx).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: const TextStyle(
              fontSize: 14,
              height: 1.45,
              color: ShodashaTheme.inkSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: confirmLabel,
            kind: destructive
                ? AppButtonKind.danger
                : AppButtonKind.primary,
            skyBlue: !destructive,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            label: cancelLabel,
            kind: AppButtonKind.secondary,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
        ],
      ),
    ),
  );
}
