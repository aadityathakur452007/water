import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

enum _StateKind { loading, empty, error, stale, content }

/// One state grammar for async surfaces: skeleton, empty, error, stale,
/// content. No raw HTTP status codes cross this boundary.
class AppStateView extends StatelessWidget {
  const AppStateView._(
    this._kind, {
    super.key,
    this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.skeletonLines = 3,
    this.isNetwork = false,
    this.child,
  });

  factory AppStateView.loading({Key? key, int lines = 3, String? message}) =>
      AppStateView._(
        _StateKind.loading,
        key: key,
        message: message,
        skeletonLines: lines,
      );

  factory AppStateView.empty({
    Key? key,
    required String title,
    String? message,
    IconData icon = Icons.inbox_outlined,
    String? actionLabel,
    VoidCallback? onAction,
  }) => AppStateView._(
    _StateKind.empty,
    key: key,
    title: title,
    message: message,
    icon: icon,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  factory AppStateView.error({
    Key? key,
    bool isNetwork = false,
    String? title,
    String? message,
    String? actionLabel,
    VoidCallback? onRetry,
    IconData? icon,
  }) => AppStateView._(
    _StateKind.error,
    key: key,
    title: title ?? (isNetwork ? "You're offline" : 'Server problem'),
    message:
        message ??
        (isNetwork
            ? 'Check your connection and try again.'
            : "We couldn't load this right now. Try again in a moment."),
    icon: icon ?? (isNetwork ? Icons.cloud_off : Icons.error_outline),
    actionLabel: actionLabel ?? 'Retry',
    onAction: onRetry,
    isNetwork: isNetwork,
  );

  factory AppStateView.stale({
    Key? key,
    String? title,
    String? message,
    String? actionLabel,
    VoidCallback? onRetry,
  }) => AppStateView._(
    _StateKind.stale,
    key: key,
    title: title ?? 'Showing last update',
    message: message ?? 'Refresh to see the latest.',
    icon: Icons.history,
    actionLabel: actionLabel ?? 'Refresh',
    onAction: onRetry,
  );

  factory AppStateView.content({Key? key, required Widget child}) =>
      AppStateView._(_StateKind.content, key: key, child: child);

  final _StateKind _kind;
  final String? title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final int skeletonLines;
  final bool isNetwork;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (_kind == _StateKind.content) return child ?? const SizedBox.shrink();
    if (_kind == _StateKind.loading) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final skel = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SkeletonBlock(width: 148, height: 14),
          const SizedBox(height: AppSpacing.md),
          const _SkeletonBlock(width: double.infinity, height: 72),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < skeletonLines; i++) ...[
            _SkeletonBlock(width: i.isEven ? double.infinity : 220, height: 12),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      );
      return Semantics(
        container: true,
        label: message ?? 'Loading',
        child: ExcludeSemantics(
          child: Padding(
            key: const Key('app-state-loading'),
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: reduceMotion ? skel : _ShimmerWrap(child: skel),
          ),
        ),
      );
    }

    final isDark = ShodashaTheme.isDark(context);
    final tint = switch (_kind) {
      _StateKind.empty => ShodashaTheme.blueTintOf(context),
      _StateKind.stale =>
        isDark ? const Color(0xFF2D220A) : ShodashaTheme.solarTint,
      _StateKind.error => isNetwork
          ? (isDark ? const Color(0xFF2D220A) : ShodashaTheme.solarTint)
          : ShodashaTheme.danger.withValues(alpha: isDark ? 0.22 : 0.08),
      _StateKind.loading || _StateKind.content =>
        ShodashaTheme.blueTintOf(context),
    };
    final tone = switch (_kind) {
      _StateKind.empty => ShodashaTheme.blueAccentOf(context),
      _StateKind.stale =>
        isDark ? const Color(0xFFFDE68A) : ShodashaTheme.warning,
      _StateKind.error => isNetwork
          ? (isDark ? const Color(0xFFFDE68A) : ShodashaTheme.warning)
          : (isDark ? const Color(0xFFF87171) : ShodashaTheme.danger),
      _StateKind.loading || _StateKind.content =>
        ShodashaTheme.blueAccentOf(context),
    };

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: ShodashaTheme.minTarget,
          height: ShodashaTheme.minTarget,
          decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
          child: Icon(icon, size: 24, color: tone),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          title ?? '',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (message != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            message!,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (onAction != null) ...[
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: actionLabel ?? 'Retry',
            kind: AppButtonKind.secondary,
            skyBlue: true,
            onPressed: onAction,
            expand: false,
            height: ShodashaTheme.minTarget,
          ),
        ],
      ],
    );

    return Semantics(
      container: true,
      liveRegion: _kind == _StateKind.error,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: reduceMotion
                ? body
                : TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 220),
                    curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                    builder: (context, t, child) => Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scale: 0.95 + (0.05 * t),
                        child: child,
                      ),
                    ),
                    child: body,
                  ),
          ),
        ),
      ),
    );
  }
}

class _ShimmerWrap extends StatefulWidget {
  const _ShimmerWrap({required this.child});

  final Widget child;

  @override
  State<_ShimmerWrap> createState() => _ShimmerWrapState();
}

class _ShimmerWrapState extends State<_ShimmerWrap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final slide = -1.0 + (_controller.value * 3.0);
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(slide - 0.6, -0.2),
            end: Alignment(slide + 0.6, 0.2),
            colors: const [
              Color(0x00FFFFFF),
              Color(0x88FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: const [0.1, 0.5, 0.9],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

class _SkeletonBlock extends StatelessWidget {
  const _SkeletonBlock({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: ShodashaTheme.skeletonOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
      ),
    );
  }
}
