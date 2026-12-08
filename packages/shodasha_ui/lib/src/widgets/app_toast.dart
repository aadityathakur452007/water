import 'dart:async';
import 'dart:math' as math;

import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

enum AppToastTone { info, success, error }

OverlayEntry? _activeToastEntry;
bool _activeToastRemoved = false;
Timer? _activeToastTimer;

void _dismissActiveToast() {
  _activeToastTimer?.cancel();
  _activeToastTimer = null;
  final entry = _activeToastEntry;
  final alreadyRemoved = _activeToastRemoved;
  _activeToastEntry = null;
  _activeToastRemoved = true;
  if (entry != null && !alreadyRemoved) {
    try {
      entry.remove();
    } catch (_) {
      // Entry was already detached by an ancestor Overlay teardown.
    }
  }
}

/// Shows a floating Dew + `g1455` glass toast pill (green success, blue info,
/// red error) positioned cleanly above the floating home bar without obstructing
/// interactive content.
void showAppToast(
  BuildContext context,
  String message, {
  AppToastTone tone = AppToastTone.info,
  Duration duration = const Duration(milliseconds: 2800),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _dismissActiveToast();

  final glassTone = switch (tone) {
    AppToastTone.success => AppGlassTone.green,
    AppToastTone.error => AppGlassTone.red,
    AppToastTone.info => AppGlassTone.blue,
  };
  final spec = AppGlassToneSpec.of(glassTone);
  final icon = switch (tone) {
    AppToastTone.error => Icons.error_outline_rounded,
    AppToastTone.success => Icons.check_circle_rounded,
    AppToastTone.info => Icons.info_outline_rounded,
  };

  final bottomInset = math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.viewInsetsOf(context).bottom,
  );
  // Clears the floating 74dp home bar + 12dp gap so it never overlaps nav tabs.
  final bottomOffset = bottomInset + 96.0;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _DewToastOverlay(
      message: message,
      icon: icon,
      spec: spec,
      bottomOffset: bottomOffset,
      displayDuration: duration,
      onDismissed: () {
        if (identical(_activeToastEntry, entry)) {
          _dismissActiveToast();
        } else {
          try {
            entry.remove();
          } catch (_) {}
        }
      },
    ),
  );

  _activeToastEntry = entry;
  _activeToastRemoved = false;
  overlay.insert(entry);
}

class _DewToastOverlay extends StatefulWidget {
  const _DewToastOverlay({
    required this.message,
    required this.icon,
    required this.spec,
    required this.bottomOffset,
    required this.displayDuration,
    required this.onDismissed,
  });

  final String message;
  final IconData icon;
  final AppGlassToneSpec spec;
  final double bottomOffset;
  final Duration displayDuration;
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
  Timer? _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    _timer = Timer(widget.displayDuration, _dismiss);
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
    if (mounted) {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final anim = reduce
        ? const AlwaysStoppedAnimation<double>(1.0)
        : CurvedAnimation(
            parent: _ctrl,
            curve: AppMotion.spring,
            reverseCurve: Curves.easeIn,
          );

    return Positioned(
      left: 16,
      right: 16,
      bottom: widget.bottomOffset,
      child: IgnorePointer(
        ignoring: false,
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
                  child: GestureDetector(
                    onTap: _dismiss,
                    onVerticalDragEnd: (d) {
                      if ((d.primaryVelocity ?? 0) > 120) _dismiss();
                    },
                    child: Semantics(
                      liveRegion: true,
                      label: widget.message,
                      child: Material(
                        type: MaterialType.transparency,
                        child: GlassAbove(
                          lift: kGlassModalLift,
                          child: GlassSurface(
                            borderRadius: kGlassCapsule,
                            labelled: false,
                            finish: GlassFinish.regularLight.copyWith(
                              tint: widget.spec.glassTint,
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: kGlassCapsule,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    widget.spec.top.withValues(alpha: 0.88),
                                    widget.spec.bottom.withValues(alpha: 0.94),
                                  ],
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.45),
                                  width: 0.9,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: widget.spec.shadow,
                                    blurRadius: 18,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      widget.icon,
                                      size: 19,
                                      color: Colors.white,
                                      shadows: widget.spec.inkShadow != null
                                          ? [widget.spec.inkShadow!]
                                          : null,
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        widget.message,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          height: 1.35,
                                          shadows: widget.spec.inkShadow != null
                                              ? [widget.spec.inkShadow!]
                                              : null,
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
      ),
    );
  }
}
