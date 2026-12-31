import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_button.dart';
import 'app_icon_button.dart';

/// Consistent sheet body: title row, scrollable content, optional sticky
/// footer, safe-area bottom.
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
    final mqHeight = MediaQuery.sizeOf(context).height;
    final topPad = MediaQuery.viewPaddingOf(context).top;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = math.max(
      200.0,
      math.min(mqHeight * 0.9, mqHeight - keyboardInset - topPad - 16.0),
    );

    final surfaceColor = ShodashaTheme.surfaceOf(context);
    final borderColor = ShodashaTheme.borderOf(context);
    final mutedColor = ShodashaTheme.mutedOf(context);

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Material(
          type: MaterialType.canvas,
          color: surfaceColor,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(ShodashaTheme.radiusSheet),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showHandle)
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(
                      top: AppSpacing.sm,
                      bottom: AppSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: mutedColor.withValues(alpha: 0.35),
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
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: ShodashaType.titleOf(context),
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
                  child: Scrollbar(
                    controller: controller,
                    child: SingleChildScrollView(
                      controller: controller,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: padding,
                      child: child,
                    ),
                  ),
                ),
                if (footer != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight * 0.42),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: surfaceColor,
                        border: Border(
                          top: BorderSide(color: borderColor),
                        ),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.md,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        child: footer,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a crisp Material modal bottom sheet wrapping [AppSheet].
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
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    barrierColor: barrierColor,
    backgroundColor: ShodashaTheme.surfaceOf(context),
    clipBehavior: Clip.antiAlias,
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

/// Opens a clean Material [AlertDialog] styled with Dew tokens.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,
  List<AppDialogAction<T>> actions = const [],
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) => AlertDialog(
      backgroundColor: ShodashaTheme.surfaceOf(ctx),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: ShodashaTheme.borderOf(ctx)),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: ShodashaTheme.inkOf(ctx),
        ),
      ),
      content: content ??
          (message != null
              ? Text(
                  message,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: ShodashaTheme.inkSecondaryOf(ctx),
                  ),
                )
              : null),
      actions: [
        for (final a in actions)
          TextButton(
            onPressed: () {
              a.onPressed?.call();
              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop(a.value);
              }
            },
            style: TextButton.styleFrom(
              foregroundColor: a.isDestructive
                  ? ShodashaTheme.danger
                  : a.isDefault
                      ? ShodashaTheme.blueAccentOf(ctx)
                      : ShodashaTheme.inkSecondaryOf(ctx),
              textStyle: TextStyle(
                fontWeight: a.isDefault ? FontWeight.w700 : FontWeight.w600,
              ),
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
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: ShodashaTheme.inkSecondaryOf(ctx),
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
              foregroundColor: ShodashaTheme.mutedOf(ctx),
            ),
            child: Text(cancelLabel),
          ),
        ],
      ),
    ),
  );
}
