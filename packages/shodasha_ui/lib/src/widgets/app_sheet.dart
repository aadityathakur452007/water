import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_button.dart';
import 'app_icon_button.dart';

class _InGlassSheetScope extends InheritedWidget {
  const _InGlassSheetScope({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InGlassSheetScope>() != null;

  @override
  bool updateShouldNotify(_InGlassSheetScope oldWidget) => false;
}

/// High-clarity translucent white glass finish for forms and sheets so
/// foreground labels and inputs stay legible with zero background bleed.
final GlassFinish _kReadableSheetFinish = GlassFinish.regularLight.copyWith(
  tint: const Color(0xF5FFFFFF),
);

final GlassFinish _kReadableLargeSheetFinish = GlassFinish.regularLight.copyWith(
  tint: const Color(0xFCFFFFFF),
);

/// Consistent sheet body: title row, scrollable content, optional sticky
/// footer, safe-area bottom. Inside [showAppSheet] the surrounding
/// `showGlassSheet` owns the outer glass shape and drag grabber.
class AppSheet extends StatelessWidget {
  const AppSheet({
    super.key,
    required this.child,
    this.title,
    this.onClose,
    this.footer,
    this.showHandle = true,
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
  final EdgeInsetsGeometry padding;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final hosted = _InGlassSheetScope.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    final keyboardInset = hosted ? 0.0 : MediaQuery.viewInsetsOf(context).bottom;
    final effectiveController =
        controller ?? (hosted ? PrimaryScrollController.maybeOf(context) : null);

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Material(
          type: hosted ? MaterialType.transparency : MaterialType.canvas,
          color: hosted ? null : ShodashaTheme.surface,
          clipBehavior: hosted ? Clip.none : Clip.antiAlias,
          shape: hosted
              ? null
              : const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(ShodashaTheme.radiusSheet),
                  ),
                ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showHandle && !hosted)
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
                if (title != null)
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
                            child: Text(
                              title!,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(color: ShodashaTheme.ink),
                            ),
                          ),
                        ),
                        if (onClose != null)
                          AppIconButton(
                            icon: Icons.close,
                            tooltip: 'Close',
                            onPressed: onClose,
                          ),
                      ],
                    ),
                  ),
                Flexible(
                  child: SingleChildScrollView(
                    controller: effectiveController,
                    padding: padding,
                    child: child,
                  ),
                ),
                if (footer != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    decoration: BoxDecoration(
                      color: hosted
                          ? Colors.white.withValues(alpha: 0.86)
                          : ShodashaTheme.surface,
                      border: const Border(
                        top: BorderSide(color: ShodashaTheme.border),
                      ),
                    ),
                    child: footer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens interactive drag-dismissible `g1455` GPU glass sheet with high
/// foreground legibility (`#FFFFFF` at 96% opacity over blurred rim).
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
  return showGlassSheet<T>(
    context: context,
    barrierDismissible: isDismissible,
    showGrabber: enableDrag,
    finish: _kReadableSheetFinish,
    largeFinish: _kReadableLargeSheetFinish,
    constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
    detents: expandable
        ? const [GlassSheetDetent.medium, GlassSheetDetent.large]
        : const [GlassSheetDetent.medium],
    initialDetent:
        initialLarge && expandable ? GlassSheetDetent.large : GlassSheetDetent.medium,
    builder: (sheetContext) => _InGlassSheetScope(
      child: Material(
        type: MaterialType.transparency,
        child: builder(sheetContext),
      ),
    ),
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

/// Opens a `g1455` `GlassAlert` dialog with readable light glass contrast.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,
  List<AppDialogAction<T>> actions = const [],
  bool barrierDismissible = true,
}) {
  return showGlassDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    transitionDuration: AppMotion.responsive(
      context,
      const Duration(milliseconds: 240),
    ),
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: GlassAlert(
        finish: _kReadableSheetFinish,
        title: Text(
          title,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.ink,
          ),
        ),
        message: content ??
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
            GlassAlertAction(
              label: a.label,
              isDefault: a.isDefault,
              isDestructive: a.isDestructive,
              onPressed: () {
                a.onPressed?.call();
                if (Navigator.of(ctx).canPop()) {
                  Navigator.of(ctx).pop(a.value);
                }
              },
            ),
        ],
      ),
    ),
  );
}

/// Compact two-action confirmation sheet built on `g1455` `showGlassSheet` +
/// [AppSheet] + [AppButton].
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
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, ShodashaTheme.minTarget),
              foregroundColor: ShodashaTheme.muted,
            ),
            child: Text(cancelLabel),
          ),
        ],
      ),
    ),
  );
}
