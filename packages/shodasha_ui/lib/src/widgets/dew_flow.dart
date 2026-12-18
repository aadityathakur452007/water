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

class _Token {
  const _Token(this.text, {this.place});

  final String text;

  /// Digit place from the units digit (`0` units, `1` tens, `-1` tenths);
  /// null for static (non-digit) runs.
  final int? place;

  bool get isDigit => place != null;
}

class _DewFlowState extends State<DewFlow> {
  late num _lastValue = widget.value;
  int _direction = 1;
  String? _slotCacheKey;
  double _slotW = 0;
  double _slotH = 0;

  @override
  void didUpdateWidget(DewFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _lastValue) {
      _direction = widget.value >= _lastValue ? 1 : -1;
      _lastValue = widget.value;
    }
  }

  ({double w, double h}) _measureSlot(BuildContext context, TextStyle style) {
    final scaler = MediaQuery.textScalerOf(context);
    final key =
        '${style.fontSize}|${style.fontWeight}|${style.fontFamily}|'
        '${style.letterSpacing}|${style.height}|${scaler.scale(1)}';
    if (_slotCacheKey == key && _slotW > 0) return (w: _slotW, h: _slotH);
    var wMax = 0.0;
    var hMax = 0.0;
    for (var d = 0; d <= 9; d++) {
      final p = TextPainter(
        text: TextSpan(text: '$d', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      wMax = math.max(wMax, p.width);
      hMax = math.max(hMax, p.height);
      p.dispose();
    }
    final pair = TextPainter(
      text: TextSpan(text: '00', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    wMax = math.max(wMax, pair.width / 2);
    hMax = math.max(hMax, pair.height);
    pair.dispose();
    // Strip line height: one multiline Text carries all 20 rows, so its
    // per-line height is the exact scroll step.
    final strip = TextPainter(
      text: TextSpan(
        text: [for (var i = 0; i < 20; i++) '${i % 10}'].join('\n'),
        style: style,
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    wMax = math.max(wMax, strip.width);
    hMax = strip.height / 20;
    strip.dispose();
    _slotCacheKey = key;
    _slotW = wMax;
    _slotH = hMax;
    return (w: wMax, h: hMax);
  }

  List<_Token> _tokenize(String formatted) {
    final runes = formatted.runes.toList();
    final dot = runes.indexOf(0x2E);
    final digitIdx = <int>[
      for (var i = 0; i < runes.length; i++)
        if (runes[i] >= 48 && runes[i] <= 57) i,
    ];
    final intCount = digitIdx.where((i) => dot < 0 || i < dot).length;
    final tokens = <_Token>[];
    final buf = StringBuffer();
    var intOrdinal = 0;
    var fracOrdinal = 0;
    void flush() {
      if (buf.isEmpty) return;
      tokens.add(_Token(buf.toString()));
      buf.clear();
    }

    for (var i = 0; i < runes.length; i++) {
      final r = runes[i];
      if (r >= 48 && r <= 57) {
        flush();
        final int place;
        if (dot >= 0 && i > dot) {
          place = -(fracOrdinal + 1);
          fracOrdinal++;
        } else {
          place = intCount - 1 - intOrdinal;
          intOrdinal++;
        }
        tokens.add(_Token(String.fromCharCode(r), place: place));
      } else {
        buf.writeCharCode(r);
      }
    }
    flush();
    return tokens;
  }

  @override
  Widget build(BuildContext context) {
    final formatted = widget.format?.call(widget.value) ?? '${widget.value}';
    final baseStyle = (widget.style ?? DefaultTextStyle.of(context).style)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

    if (MediaQuery.disableAnimationsOf(context)) {
      return Text(formatted, style: baseStyle);
    }

    final slot = _measureSlot(context, baseStyle);
    final tokens = _tokenize(formatted);
    final dir = _direction;

    return Semantics(
      label: formatted,
      excludeSemantics: true,
      child: AnimatedSize(
        duration: AppMotion.normal,
        curve: AppMotion.easeOut,
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in tokens)
              if (t.isDigit)
                _DigitColumn(
                  key: ValueKey('d${t.place}'),
                  digit: int.parse(t.text),
                  place: t.place!,
                  direction: dir,
                  style: baseStyle,
                  slotW: slot.w,
                  slotH: slot.h,
                )
              else
                Text(t.text, style: baseStyle),
          ],
        ),
      ),
    );
  }
}

/// One odometer column: a `0..9,0..9` strip scrolled by fractional offset
/// inside a fixed slot, so single-digit changes never change layout width
/// and rapid taps retarget mid-roll instead of restarting.
class _DigitColumn extends StatefulWidget {
  const _DigitColumn({
    super.key,
    required this.digit,
    required this.place,
    required this.direction,
    required this.style,
    required this.slotW,
    required this.slotH,
  });

  final int digit;
  final int place;
  final int direction;
  final TextStyle style;
  final double slotW;
  final double slotH;

  @override
  State<_DigitColumn> createState() => _DigitColumnState();
}

class _DigitColumnState extends State<_DigitColumn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: _durationFor(widget.place),
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _c,
    curve: AppMotion.easeOut,
  );
  double _from = 0;
  double _to = 0;

  static Duration _durationFor(int place) => AppMotion.normal +
      Duration(milliseconds: place.abs().clamp(0, 3) * 20);

  @override
  void initState() {
    super.initState();
    _from = _to = widget.digit.toDouble();
  }

  double get _pos => _from + (_to - _from) * _curved.value;

  @override
  void didUpdateWidget(_DigitColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.digit == oldWidget.digit && widget.place == oldWidget.place) {
      return;
    }
    final cur = _pos;
    final d = widget.digit.toDouble();
    final target = widget.direction >= 0
        ? cur + ((d - cur) % 10)
        : cur - ((cur - d) % 10);
    if (target == cur) return;
    _from = cur;
    _to = target;
    _c.duration = _durationFor(widget.place);
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _curved.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strip = Text(
      [for (var i = 0; i < 20; i++) '${i % 10}'].join('\n'),
      style: widget.style,
      textAlign: TextAlign.center,
    );
    return SizedBox(
      width: widget.slotW,
      height: widget.slotH,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          maxWidth: widget.slotW,
          maxHeight: widget.slotH * 20,
          child: AnimatedBuilder(
            animation: _curved,
            builder: (context, child) {
              final pos = _from + (_to - _from) * _curved.value;
              return Transform.translate(
                offset: Offset(0, -(pos % 10) * widget.slotH),
                child: child,
              );
            },
            child: strip,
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
