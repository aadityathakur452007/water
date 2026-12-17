import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

/// Rolling digit motion inspired by Dew (`flow.tsx`): changing digits slide
/// softly in the direction the figure moved, keyed from the right so units
/// stay aligned and columns open cleanly without scale shrink-pops.
class DewFlow extends StatefulWidget {
  const DewFlow({
    super.key,
    required this.value,
    this.format,
    this.style,
  });

  final num value;
  final String Function(num value)? format;
  final TextStyle? style;

  @override
  State<DewFlow> createState() => _DewFlowState();
}

class _DewFlowState extends State<DewFlow> {
  late num _lastValue = widget.value;
  int _direction = 1;

  @override
  void didUpdateWidget(DewFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _lastValue) {
      _direction = widget.value >= _lastValue ? 1 : -1;
      _lastValue = widget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final formatted = widget.format?.call(widget.value) ?? '${widget.value}';
    final baseStyle = (widget.style ?? DefaultTextStyle.of(context).style)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    if (MediaQuery.disableAnimationsOf(context)) {
      return Text(formatted, style: baseStyle);
    }

    final chars = formatted.split('');
    final dir = _direction;

    return Semantics(
      label: formatted,
      excludeSemantics: true,
      child: AnimatedSize(
        duration: AppMotion.flow,
        curve: AppMotion.spring,
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chars.length; i++)
              _FlowColumn(
                key: ValueKey(
                  '${_isDigit(chars[i]) ? 'd' : 's'}${chars.length - i}',
                ),
                char: chars[i],
                isDigit: _isDigit(chars[i]),
                direction: dir,
                style: baseStyle,
              ),
          ],
        ),
      ),
    );
  }

  bool _isDigit(String c) {
    if (c.length != 1) return false;
    final code = c.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }
}

class _FlowColumn extends StatelessWidget {
  const _FlowColumn({
    super.key,
    required this.char,
    required this.isDigit,
    required this.direction,
    required this.style,
  });

  final String char;
  final bool isDigit;
  final int direction;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (!isDigit) {
      return Text(char, style: style);
    }

    return ClipRect(
      child: AnimatedSwitcher(
        duration: AppMotion.flow,
        reverseDuration: AppMotion.fast,
        switchInCurve: AppMotion.spring,
        switchOutCurve: AppMotion.easeOut,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.center,
          children: [
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        ),
        transitionBuilder: (child, animation) {
          final isEntering = child.key == ValueKey(char);
          final dy = isEntering ? direction * 0.35 : -direction * 0.35;
          final offset = Tween<Offset>(
            begin: Offset(0, dy),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: offset,
              child: child,
            ),
          );
        },
        child: Text(
          char,
          key: ValueKey(char),
          style: style,
        ),
      ),
    );
  }
}

/// Stage descriptor for [DewPipeline].
class DewStage {
  const DewStage({
    required this.id,
    required this.label,
    required this.icon,
    this.detail,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? detail;
}

/// Liquid-poured circular bead stepper inspired by Dew (`pipeline.tsx`).
class DewPipeline extends StatefulWidget {
  const DewPipeline({
    super.key,
    required this.stages,
    required this.at,
    this.working = false,
    this.tone = AppGlassTone.blue,
  });

  final List<DewStage> stages;
  final int at;
  final bool working;
  final AppGlassTone tone;

  @override
  State<DewPipeline> createState() => _DewPipelineState();
}

class _DewPipelineState extends State<DewPipeline>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpin();
  }

  @override
  void didUpdateWidget(DewPipeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSpin();
  }

  void _syncSpin() {
    final reduce = mounted && MediaQuery.disableAnimationsOf(context);
    if (widget.working &&
        !reduce &&
        widget.at > 0 &&
        widget.at <= widget.stages.length) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      if (_spin.isAnimating) _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.stages.length;
    if (count == 0) return const SizedBox.shrink();

    final reduce = MediaQuery.disableAnimationsOf(context);
    final spec = AppGlassToneSpec.of(widget.tone);
    final span = math.max(1, count - 1);
    final reach = (widget.at - 1).clamp(0, span);
    final fraction = count <= 1 ? 1.0 : reach / span;

    return LayoutBuilder(
      builder: (context, constraints) {
        final colWidth = constraints.maxWidth / count;
        final tubeLeft = colWidth / 2;
        final tubeWidth = math.max(0.0, constraints.maxWidth - colWidth);

        return Stack(
          alignment: Alignment.topCenter,
          children: [
            // Recessed connecting well + clip-poured liquid fill left-to-right.
            Positioned(
              top: 19,
              left: tubeLeft,
              width: tubeWidth,
              height: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ShodashaTheme.well,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1F0F172A),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: fraction),
                    duration: reduce ? Duration.zero : AppMotion.pourDuration,
                    curve: AppMotion.pour,
                    builder: (context, value, child) => Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: value.clamp(0.0, 1.0),
                      child: child,
                    ),
                    child: SizedBox(
                      width: tubeWidth,
                      height: 10,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [spec.top, spec.mid, spec.bottom],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: _PipelineBeadColumn(
                      stage: widget.stages[i],
                      isDone: i < widget.at - 1 ||
                          (i == widget.at - 1 && !widget.working),
                      isWorking: i == widget.at - 1 && widget.working,
                      tone: widget.tone,
                      spec: spec,
                      spin: _spin,
                      reduceMotion: reduce,
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _PipelineBeadColumn extends StatelessWidget {
  const _PipelineBeadColumn({
    required this.stage,
    required this.isDone,
    required this.isWorking,
    required this.tone,
    required this.spec,
    required this.spin,
    required this.reduceMotion,
  });

  final DewStage stage;
  final bool isDone;
  final bool isWorking;
  final AppGlassTone tone;
  final AppGlassToneSpec spec;
  final Animation<double> spin;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final active = isDone || isWorking;
    final beadTone = active ? tone : AppGlassTone.white;
    final beadSpec = AppGlassToneSpec.of(beadTone);
    final inkShadows =
        active && beadSpec.inkShadow != null ? [beadSpec.inkShadow!] : null;

    return Semantics(
      label: stage.label,
      selected: isWorking,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: ShodashaTheme.minTarget,
            height: ShodashaTheme.minTarget,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isWorking && !reduceMotion)
                  Positioned.fill(
                    child: RotationTransition(
                      turns: spin,
                      child: CustomPaint(
                        painter: _BeadRingPainter(color: spec.mid),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: DewBeadSurface(
                    tone: beadTone,
                    shape: BoxShape.circle,
                    shadowEnabled: active,
                    child: Center(
                      child: AppIcon(
                        isDone ? AppIcons.check : stage.icon,
                        size: 18,
                        color: active ? Colors.white : ShodashaTheme.muted,
                        shadows: inkShadows,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            stage.label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
              color: active ? ShodashaTheme.ink : ShodashaTheme.muted,
              height: 1.15,
            ),
          ),
          if (stage.detail != null) ...[
            const SizedBox(height: 2),
            Text(
              stage.detail!,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BeadRingPainter extends CustomPainter {
  const _BeadRingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.65)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final rect = Offset.zero & size;
    canvas.drawArc(
      rect.deflate(1.2),
      -math.pi / 2,
      math.pi * 0.72,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_BeadRingPainter oldDelegate) => oldDelegate.color != color;
}
