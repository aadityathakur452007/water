import 'package:material_ui/material_ui.dart';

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
