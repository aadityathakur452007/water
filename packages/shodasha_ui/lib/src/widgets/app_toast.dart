import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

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

/// Shows an interruptible floating 5-layer Dew glass toast pill (`green`
/// success, `blue` info, `red` error) reacting live to keyboard `viewInsets`
/// and nav-bar clearance.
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
  late _ToastPayload _payload = widget.initialPayload;
  Timer? _timer;
  bool _closing = false;
  double _dragDy = 0.0;

  @override
  void initState() {
    super.initState();
    _activeToastState = this;
    _ctrl.forward();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer(_payload.displayDuration, _dismiss);
  }

  void retarget(_ToastPayload next) {
    if (!mounted) return;
    _timer?.cancel();
    _closing = false;
    setState(() {
      _payload = next;
      _dragDy = 0.0;
    });
    if (_ctrl.status == AnimationStatus.reverse ||
        _ctrl.status == AnimationStatus.dismissed) {
      _ctrl.forward();
    }
    _startTimer();
  }

  Future<void> _dismiss() async {
    if (_closing || !mounted) return;
    _closing = true;
    _timer?.cancel();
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
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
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

    return AnimatedPositioned(
      duration: reduce ? Duration.zero : AppMotion.normal,
      curve: AppMotion.easeOut,
      left: 16,
      right: 16,
      bottom: bottomOffset,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kMaxContentWidth - 32),
          child: FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.25),
                  end: Offset.zero,
                ).animate(anim),
                child: Transform.translate(
                  offset: Offset(0, _dragDy),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismiss,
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
                      }
                    },
                    child: Semantics(
                      liveRegion: true,
                      label: _payload.message,
                      child: Material(
                        type: MaterialType.transparency,
                        child: AnimatedSize(
                          duration: reduce ? Duration.zero : AppMotion.fast,
                          curve: AppMotion.spring,
                          child: DewBeadSurface(
                            tone: glassTone,
                            borderRadius: BorderRadius.circular(999),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            child: AnimatedSwitcher(
                              duration:
                                  reduce ? Duration.zero : AppMotion.fast,
                              switchInCurve: AppMotion.easeOut,
                              switchOutCurve: AppMotion.easeOut,
                              child: Row(
                                key: ValueKey(_payload.id),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AppIcon(
                                    _payload.icon,
                                    size: 17,
                                    color: Colors.white,
                                    shadows: inkShadows,
                                  ),
                                  const SizedBox(width: 8),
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
                        ),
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
