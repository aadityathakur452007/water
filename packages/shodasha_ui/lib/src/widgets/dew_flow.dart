import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Rolling digit motion inspired by Dew (`flow.tsx`): changing digits slide
/// softly in the direction the figure moved, keyed from the right so units
/// stay aligned and columns open cleanly.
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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < chars.length; i++)
            _FlowColumn(
              key: ValueKey('${_isDigit(chars[i]) ? 'd' : 's'}${chars.length - i}'),
              char: chars[i],
              isDigit: _isDigit(chars[i]),
              direction: dir,
              style: baseStyle,
            ),
        ],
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

    return AnimatedSize(
      duration: AppMotion.flow,
      curve: AppMotion.spring,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: AppMotion.flow,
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
            final dy = isEntering ? direction * 0.42 : -direction * 0.42;
            final offset = Tween<Offset>(
              begin: Offset(0, dy),
              end: Offset.zero,
            ).animate(animation);
            final scale = Tween<double>(begin: 0.92, end: 1.0).animate(animation);
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: offset,
                child: ScaleTransition(
                  scale: scale,
                  child: child,
                ),
              ),
            );
          },
          child: Text(
            char,
            key: ValueKey(char),
            style: style,
          ),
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
    if (widget.working && !reduce && widget.at > 0 && widget.at <= widget.stages.length) {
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
            // Recessed connecting well + liquid fill pouring left-to-right.
            Positioned(
              top: 20,
              left: tubeLeft,
              width: tubeWidth,
              height: 8,
              child: Container(
                decoration: BoxDecoration(
                  color: ShodashaTheme.skeletonOf(context),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1F0F172A),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedContainer(
                    duration: reduce ? Duration.zero : AppMotion.pourDuration,
                    curve: AppMotion.pour,
                    width: tubeWidth * fraction,
                    height: 8,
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: _PipelineBeadColumn(
                      stage: widget.stages[i],
                      isDone: i < widget.at - 1 || (i == widget.at - 1 && !widget.working),
                      isWorking: i == widget.at - 1 && widget.working,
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
    required this.spec,
    required this.spin,
    required this.reduceMotion,
  });

  final DewStage stage;
  final bool isDone;
  final bool isWorking;
  final AppGlassToneSpec spec;
  final Animation<double> spin;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final active = isDone || isWorking;
    final whiteSpec = AppGlassToneSpec.of(AppGlassTone.white);
    final duration = reduceMotion ? Duration.zero : AppMotion.flow;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 48,
          height: 48,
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
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.spring,
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: active
                        ? [spec.top, spec.mid, spec.bottom]
                        : [whiteSpec.top, whiteSpec.mid, whiteSpec.bottom],
                  ),
                  border: Border.all(
                    color: active ? spec.edge : const Color(0x260F172A),
                    width: 0.9,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: active ? spec.shadow : const Color(0x1F0F172A),
                      blurRadius: active ? 12 : 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Specular top gloss cap
                    Positioned(
                      top: 2,
                      left: 7,
                      right: 7,
                      height: 14,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              active ? spec.gloss : const Color(0xD9FFFFFF),
                              const Color(0x00FFFFFF),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Icon(
                      isDone ? Icons.check_rounded : stage.icon,
                      size: 19,
                      color: active ? Colors.white : ShodashaTheme.mutedOf(context),
                      shadows: active && spec.inkShadow != null
                          ? [spec.inkShadow!]
                          : null,
                    ),
                  ],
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
            color: active
                ? ShodashaTheme.inkOf(context)
                : ShodashaTheme.mutedOf(context),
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
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.mutedOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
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
    canvas.drawArc(rect.deflate(1.2), -math.pi / 2, math.pi * 0.72, false, paint);
  }

  @override
  bool shouldRepaint(_BeadRingPainter oldDelegate) => oldDelegate.color != color;
}
