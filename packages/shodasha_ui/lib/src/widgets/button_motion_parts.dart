import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Apple rubber-band displacement formula: resists progressively as finger
/// moves past the grab point so motion stays within [dimension].
double rubberBandDisplacement(
  double overshoot,
  double dimension, [
  double constant = 0.55,
]) {
  if (dimension <= 0) return 0.0;
  return (overshoot * dimension * constant) /
      (dimension + constant * overshoot.abs());
}

/// Interactive tactile "Jelly Motion" wrapper for primary buttons:
/// 1. Instant pointer-down compression + light haptic (`0ms` wait).
/// 2. Bounded rubber-band finger follow with subtle organic squash/stretch.
/// 3. Velocity-aware damped [SpringSimulation] settle on release.
/// 4. Safe drag-out cancel (`cancelSlop`) + reduced-motion fallback.
class JellyPressMotion extends StatefulWidget {
  const JellyPressMotion({
    super.key,
    required this.enabled,
    required this.child,
    this.onTap,
    this.onPressChanged,
    this.maxTravelX = 8.0,
    this.maxTravelY = 5.0,
    this.cancelSlop = 28.0,
  });

  final bool enabled;
  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onPressChanged;
  final double maxTravelX;
  final double maxTravelY;
  final double cancelSlop;

  @override
  State<JellyPressMotion> createState() => _JellyPressMotionState();
}

class _JellyPressMotionState extends State<JellyPressMotion>
    with TickerProviderStateMixin {
  // Tactile & composed spring: 1–2 gentle damped settles, zero erratic jitter.
  static final SpringDescription _translateSpring = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 18.0,
  );
  static final SpringDescription _scaleSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 19.0,
  );

  late final AnimationController _xCtrl = AnimationController.unbounded(
    vsync: this,
    value: 0.0,
  );
  late final AnimationController _yCtrl = AnimationController.unbounded(
    vsync: this,
    value: 0.0,
  );
  late final AnimationController _scaleCtrl = AnimationController.unbounded(
    vsync: this,
    value: 1.0,
  );

  int? _activePointer;
  Offset? _grabLocal;
  VelocityTracker? _velocityTracker;
  bool _cancelledByDrag = false;
  bool _pressed = false;

  @override
  void didUpdateWidget(JellyPressMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && (_pressed || _activePointer != null)) {
      _activePointer = null;
      _grabLocal = null;
      _velocityTracker = null;
      _cancelledByDrag = true;
      _setPressed(false);
      _springHome(Offset.zero);
    }
  }

  @override
  void dispose() {
    _xCtrl.dispose();
    _yCtrl.dispose();
    _scaleCtrl.dispose();
    super.dispose();
  }

  void _setPressed(bool next) {
    if (_pressed == next) return;
    _pressed = next;
    widget.onPressChanged?.call(next);
  }

  void _onPointerDown(PointerDownEvent e) {
    if (!widget.enabled || _activePointer != null) return;
    _activePointer = e.pointer;
    _grabLocal = e.localPosition;
    _cancelledByDrag = false;
    _velocityTracker = VelocityTracker.withKind(e.kind)
      ..addPosition(e.timeStamp, e.localPosition);

    HapticFeedback.lightImpact();
    _setPressed(true);

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _xCtrl.value = 0.0;
      _yCtrl.value = 0.0;
      _scaleCtrl.value = 1.0;
      return;
    }

    _xCtrl.stop();
    _yCtrl.stop();
    _scaleCtrl.animateTo(
      0.965,
      duration: AppMotion.press,
      curve: AppMotion.easeOut,
    );
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer != _activePointer || _grabLocal == null) return;
    _velocityTracker?.addPosition(e.timeStamp, e.localPosition);

    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final s = box.size;
      final slop = widget.cancelSlop;
      final outside = e.localPosition.dx < -slop ||
          e.localPosition.dx > s.width + slop ||
          e.localPosition.dy < -slop ||
          e.localPosition.dy > s.height + slop;
      if (outside) {
        if (!_cancelledByDrag) {
          _cancelledByDrag = true;
          _setPressed(false);
          _springHome(Offset.zero);
        }
        return;
      }
    }

    if (_cancelledByDrag || MediaQuery.disableAnimationsOf(context)) return;

    final dx = e.localPosition.dx - _grabLocal!.dx;
    final dy = e.localPosition.dy - _grabLocal!.dy;
    _xCtrl.value = rubberBandDisplacement(dx, widget.maxTravelX);
    _yCtrl.value = rubberBandDisplacement(dy, widget.maxTravelY);
  }

  void _onPointerUp(PointerUpEvent e) {
    if (e.pointer != _activePointer) return;
    final rawVel = _velocityTracker?.getVelocity().pixelsPerSecond ?? Offset.zero;
    final shouldTap = widget.enabled && !_cancelledByDrag;

    _activePointer = null;
    _grabLocal = null;
    _velocityTracker = null;
    _setPressed(false);

    // Scale velocity gently and clamp so fast flicks feel springy without wild jumps.
    final clampedVel = Offset(
      (rawVel.dx * 0.14).clamp(-90.0, 90.0),
      (rawVel.dy * 0.10).clamp(-65.0, 65.0),
    );
    _springHome(clampedVel);

    if (shouldTap) {
      widget.onTap?.call();
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (e.pointer != _activePointer) return;
    _activePointer = null;
    _grabLocal = null;
    _velocityTracker = null;
    _cancelledByDrag = true;
    _setPressed(false);
    _springHome(Offset.zero);
  }

  void _springHome(Offset velocity) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _xCtrl.value = 0.0;
      _yCtrl.value = 0.0;
      _scaleCtrl.value = 1.0;
      return;
    }

    if (_xCtrl.value != 0.0 || velocity.dx.abs() > 1.0) {
      _xCtrl.animateWith(
        SpringSimulation(_translateSpring, _xCtrl.value, 0.0, velocity.dx),
      );
    } else {
      _xCtrl.value = 0.0;
    }

    if (_yCtrl.value != 0.0 || velocity.dy.abs() > 1.0) {
      _yCtrl.animateWith(
        SpringSimulation(_translateSpring, _yCtrl.value, 0.0, velocity.dy),
      );
    } else {
      _yCtrl.value = 0.0;
    }

    if ((_scaleCtrl.value - 1.0).abs() > 0.0005) {
      _scaleCtrl.animateWith(
        SpringSimulation(_scaleSpring, _scaleCtrl.value, 1.0, 0.0),
      );
    } else {
      _scaleCtrl.value = 1.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? _onPointerDown : null,
      onPointerMove: widget.enabled ? _onPointerMove : null,
      onPointerUp: widget.enabled ? _onPointerUp : null,
      onPointerCancel: widget.enabled ? _onPointerCancel : null,
      child: AnimatedBuilder(
        animation: Listenable.merge([_xCtrl, _yCtrl, _scaleCtrl]),
        builder: (context, child) {
          final dx = _xCtrl.value;
          final dy = _yCtrl.value;
          final baseScale = _scaleCtrl.value;
          if (dx == 0.0 && dy == 0.0 && baseScale == 1.0) {
            return child!;
          }
          final normX = widget.maxTravelX > 0
              ? (dx.abs() / widget.maxTravelX).clamp(0.0, 1.0)
              : 0.0;
          final normY = widget.maxTravelY > 0
              ? (dy.abs() / widget.maxTravelY).clamp(0.0, 1.0)
              : 0.0;
          final scaleX = (baseScale * (1.0 + normX * 0.02 - normY * 0.012))
              .clamp(0.94, 1.03);
          final scaleY = (baseScale * (1.0 + normY * 0.02 - normX * 0.012))
              .clamp(0.94, 1.03);

          return Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.scale(
              scaleX: scaleX,
              scaleY: scaleY,
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Paints a crisp checkmark stroke from left to right based on [progress] (0..1).
class DrawnCheckMark extends StatelessWidget {
  const DrawnCheckMark({
    super.key,
    required this.progress,
    required this.color,
    this.size = 20,
    this.strokeWidth = 2.2,
  });

  final Animation<double> progress;
  final Color color;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) => CustomPaint(
          painter: _DrawnCheckPainter(
            progress: progress.value.clamp(0.0, 1.0),
            color: color,
            strokeWidth: strokeWidth,
          ),
        ),
      ),
    );
  }
}

class _DrawnCheckPainter extends CustomPainter {
  const _DrawnCheckPainter({
    required this.progress,
    required this.color,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final path = Path()
      ..moveTo(size.width * 0.20, size.height * 0.53)
      ..lineTo(size.width * 0.41, size.height * 0.74)
      ..lineTo(size.width * 0.80, size.height * 0.28);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (progress >= 1.0) {
      canvas.drawPath(path, paint);
      return;
    }

    for (final metric in path.computeMetrics()) {
      final drawLen = metric.length * progress;
      if (drawLen > 0) {
        canvas.drawPath(metric.extractPath(0, drawLen), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DrawnCheckPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Enters the success label with a 4dp upward settle (disabled under reduced motion).
class SuccessShiftLabel extends StatelessWidget {
  const SuccessShiftLabel({
    super.key,
    required this.animation,
    required this.reduceMotion,
    required this.child,
  });

  final Animation<double> animation;
  final bool reduceMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion) return child;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final dy = 4.0 * (1.0 - animation.value.clamp(0.0, 1.0));
        return Transform.translate(offset: Offset(0, dy), child: child);
      },
      child: child,
    );
  }
}

/// Shared crossfade layout builder keeping stack centered without size jumps.
Widget centeredButtonSwitcherLayout(
  Widget? currentChild,
  List<Widget> previousChildren,
) {
  return Stack(
    alignment: Alignment.center,
    children: [
      ...previousChildren,
      if (currentChild != null) currentChild,
    ],
  );
}
