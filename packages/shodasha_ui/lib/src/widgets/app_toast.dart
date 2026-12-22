import 'dart:async';
import 'dart:math' as math;

import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

enum AppToastTone { info, success, error }

/// Optional scope indicating whether the current subtree sits inside a shell
/// with a docked bottom navigation bar.
class ShodashaNavBarScope extends InheritedWidget {
  const ShodashaNavBarScope({
    super.key,
    required this.hasNavBar,
    required super.child,
  });

  final bool hasNavBar;

  static bool hasNavBarOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ShodashaNavBarScope>();
    if (scope != null) return scope.hasNavBar;
    final scaffold = Scaffold.maybeOf(context);
    return scaffold?.widget.bottomNavigationBar != null;
  }

  @override
  bool updateShouldNotify(ShodashaNavBarScope oldWidget) =>
      hasNavBar != oldWidget.hasNavBar;
}

@immutable
class _ToastPayload {
  const _ToastPayload({
    required this.id,
    required this.message,
    required this.tone,
    required this.icon,
    required this.spec,
    required this.displayDuration,
    required this.hasNavBar,
  });

  final int id;
  final String message;
  final AppToastTone tone;
  final IconData icon;
  final AppGlassToneSpec spec;
  final Duration displayDuration;
  final bool hasNavBar;
}

OverlayEntry? _activeToastEntry;
_DewToastOverlayState? _activeToastState;
int _nextToastId = 0;

void _removeActiveToastEntry() {
  final entry = _activeToastEntry;
  _activeToastEntry = null;
  _activeToastState = null;
  if (entry != null) {
    try {
      entry.remove();
    } catch (_) {
      // Entry was already detached by an ancestor Overlay teardown.
    }
  }
}

/// Shows an interruptible floating Liquid Glass toast pill (`green` success,
/// `blue` info, `red` error) with `GlassRipple` repel, animated status icon,
/// hold-to-pause auto-dismiss progress hairline, and live keyboard clearance.
void showAppToast(
  BuildContext context,
  String message, {
  AppToastTone tone = AppToastTone.info,
  Duration duration = const Duration(milliseconds: 2800),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final glassTone = switch (tone) {
    AppToastTone.success => AppGlassTone.green,
    AppToastTone.error => AppGlassTone.red,
    AppToastTone.info => AppGlassTone.blue,
  };
  final spec = AppGlassToneSpec.of(glassTone);
  final icon = switch (tone) {
    AppToastTone.error => AppIcons.error,
    AppToastTone.success => AppIcons.checkCircle,
    AppToastTone.info => AppIcons.info,
  };
  final hasNavBar = ShodashaNavBarScope.hasNavBarOf(context);
  final payload = _ToastPayload(
    id: ++_nextToastId,
    message: message,
    tone: tone,
    icon: icon,
    spec: spec,
    displayDuration: duration,
    hasNavBar: hasNavBar,
  );

  final active = _activeToastState;
  if (active != null && active.mounted && _activeToastEntry != null) {
    active.retarget(payload);
    return;
  }

  _removeActiveToastEntry();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _DewToastOverlay(
      initialPayload: payload,
      onDismissed: () {
        if (identical(_activeToastEntry, entry)) {
          _removeActiveToastEntry();
        } else {
          try {
            entry.remove();
          } catch (_) {}
        }
      },
    ),
  );

  _activeToastEntry = entry;
  overlay.insert(entry);
}

class _DewToastOverlay extends StatefulWidget {
  const _DewToastOverlay({
    required this.initialPayload,
    required this.onDismissed,
  });

  final _ToastPayload initialPayload;
  final VoidCallback onDismissed;

  @override
  State<_DewToastOverlay> createState() => _DewToastOverlayState();
}

class _DewToastOverlayState extends State<_DewToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.toastIn,
    reverseDuration: AppMotion.toastOut,
  );
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.0);
  late _ToastPayload _payload = widget.initialPayload;
  Timer? _timer;
  Timer? _progressTimer;
  bool _closing = false;
  bool _paused = false;
  double _dragDy = 0.0;

  @override
  void initState() {
    super.initState();
    _activeToastState = this;
    _ctrl.forward();
    _startTimer(resetProgress: true);
  }

  void _startTimer({required bool resetProgress}) {
    _timer?.cancel();
    _progressTimer?.cancel();
    if (resetProgress) {
      _progress.value = 0.0;
    }
    final totalMs = math.max(100, _payload.displayDuration.inMilliseconds);
    final remainingMs =
        (totalMs * (1.0 - _progress.value)).round().clamp(80, totalMs);
    _timer = Timer(Duration(milliseconds: remainingMs), _dismiss);

    const step = Duration(milliseconds: 33);
    final delta = step.inMilliseconds / totalMs;
    _progressTimer = Timer.periodic(step, (_) {
      if (!mounted || _closing || _paused) return;
      final next = (_progress.value + delta).clamp(0.0, 1.0);
      _progress.value = next;
    });
  }

  void _pauseTimer() {
    if (_closing || _paused) return;
    _paused = true;
    _timer?.cancel();
    _progressTimer?.cancel();
  }

  void _resumeTimer() {
    if (_closing || !_paused) return;
    _paused = false;
    _startTimer(resetProgress: false);
  }

  void retarget(_ToastPayload next) {
    if (!mounted) return;
    _timer?.cancel();
    _progressTimer?.cancel();
    _closing = false;
    _paused = false;
    setState(() {
      _payload = next;
      _dragDy = 0.0;
    });
    if (_ctrl.status == AnimationStatus.reverse ||
        _ctrl.status == AnimationStatus.dismissed) {
      _ctrl.forward();
    }
    _startTimer(resetProgress: true);
  }

  Future<void> _dismiss() async {
    if (_closing || !mounted) return;
    _closing = true;
    _paused = false;
    _timer?.cancel();
    _progressTimer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onDismissed();
      return;
    }
    await _ctrl.reverse();
    if (mounted && _closing) {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    if (identical(_activeToastState, this)) {
      _activeToastState = null;
    }
    _timer?.cancel();
    _progressTimer?.cancel();
    _progress.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final hasGlassHost = hasShodashaGlassHost(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final viewPaddingBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomOffset = viewInsetsBottom > 0
        ? viewInsetsBottom + 12.0
        : viewPaddingBottom + (_payload.hasNavBar ? 76.0 : 16.0);

    final anim = reduce
        ? const AlwaysStoppedAnimation<double>(1.0)
        : CurvedAnimation(
            parent: _ctrl,
            curve: AppMotion.spring,
            reverseCurve: AppMotion.easeOut,
          );

    final glassTone = switch (_payload.tone) {
      AppToastTone.success => AppGlassTone.green,
      AppToastTone.error => AppGlassTone.red,
      AppToastTone.info => AppGlassTone.blue,
    };
    final inkShadows = _payload.spec.inkShadow != null
        ? [_payload.spec.inkShadow!]
        : null;
    final pillRadius = BorderRadius.circular(999);

    final pillInner = Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: AnimatedSwitcher(
            duration: reduce ? Duration.zero : AppMotion.fast,
            switchInCurve: AppMotion.easeOut,
            switchOutCurve: AppMotion.easeOut,
            child: Row(
              key: ValueKey(_payload.id),
              mainAxisSize: MainAxisSize.min,
              children: [
                _AnimatedToastIcon(
                  payloadId: _payload.id,
                  icon: _payload.icon,
                  tone: _payload.tone,
                  shadows: inkShadows,
                  reduceMotion: reduce,
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    _payload.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      shadows: inkShadows,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!reduce)
          Positioned(
            left: 16,
            right: 16,
            bottom: 2,
            height: 2,
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: pillRadius,
                child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (context, p, _) {
                    final remaining = (1.0 - p).clamp(0.0, 1.0);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: remaining,
                        heightFactor: 1.0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.48),
                            borderRadius: pillRadius,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );

    final pill = Material(
      type: MaterialType.transparency,
      child: AnimatedSize(
        duration: reduce ? Duration.zero : AppMotion.fast,
        curve: AppMotion.spring,
        child: DewBeadSurface(
          tone: glassTone,
          borderRadius: pillRadius,
          child: AnimatedBuilder(
            animation: anim,
            builder: (context, child) => GlassSurface(
              borderRadius: pillRadius,
              labelled: false,
              finish: kPureClearLiquidFinish,
              materialize: hasGlassHost ? anim.value.clamp(0.0, 1.0) : 1.0,
              ripple: reduce ? null : kShodashaWaterRipple,
              child: child!,
            ),
            child: pillInner,
          ),
        ),
      ),
    );

    final interactivePill = Transform.translate(
      offset: Offset(0, _dragDy),
      child: Listener(
        onPointerDown: (_) => _pauseTimer(),
        onPointerUp: (_) => _resumeTimer(),
        onPointerCancel: (_) => _resumeTimer(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          onVerticalDragStart: (_) => _pauseTimer(),
          onVerticalDragUpdate: (d) {
            final next = _dragDy + d.delta.dy;
            setState(() {
              _dragDy = next < 0 ? next * 0.25 : math.min(next, 64.0);
            });
          },
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 120 || _dragDy > 28) {
              _dismiss();
            } else {
              setState(() => _dragDy = 0.0);
              _resumeTimer();
            }
          },
          child: Semantics(
            liveRegion: true,
            label: _payload.message,
            child: pill,
          ),
        ),
      ),
    );

    final animatedPill = ScaleTransition(
      scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.25),
          end: Offset.zero,
        ).animate(anim),
        child: interactivePill,
      ),
    );

    return AnimatedPositioned(
      duration: reduce ? Duration.zero : AppMotion.normal,
      curve: AppMotion.easeOut,
      left: 16,
      right: 16,
      bottom: bottomOffset,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kMaxContentWidth - 32),
          // g1455 Rule #21: avoid FadeTransition over GlassSurface when GlassHost is active.
          child: hasGlassHost
              ? animatedPill
              : FadeTransition(opacity: anim, child: animatedPill),
        ),
      ),
    );
  }
}

class _AnimatedToastIcon extends StatelessWidget {
  const _AnimatedToastIcon({
    required this.payloadId,
    required this.icon,
    required this.tone,
    required this.shadows,
    required this.reduceMotion,
  });

  final int payloadId;
  final IconData icon;
  final AppToastTone tone;
  final List<Shadow>? shadows;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.18),
      ),
      alignment: Alignment.center,
      child: AppIcon(
        icon,
        size: 15,
        color: Colors.white,
        shadows: shadows,
      ),
    );

    if (reduceMotion) return badge;

    return TweenAnimationBuilder<double>(
      key: ValueKey('toast-icon-$payloadId'),
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 260),
      curve: tone == AppToastTone.error ? AppMotion.easeOut : AppMotion.spring,
      builder: (context, t, child) {
        if (tone == AppToastTone.error) {
          final dx = math.sin(t * math.pi * 3) * (1.0 - t) * 3.0;
          return Transform.translate(offset: Offset(dx, 0), child: child);
        }
        final scale = 0.68 + (0.32 * t);
        return Transform.scale(scale: scale, child: child);
      },
      child: badge,
    );
  }
}
