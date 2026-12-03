// Direction A Water-Glass Action Stack (`ModeSelectionCards`):
// Primary sky-blue water-glass hero ("Instant order") + secondary frosted
// white-glass strip ("Subscribe") + quiet RO+UV trust reassurance below.
// Features animated entrance (Fade + 8px Slide) and animated water-fill on click.

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme.dart';
import '../../../shared/ui/status_pill.dart';

class ModeSelectionCards extends StatefulWidget {
  const ModeSelectionCards({
    super.key,
    required this.onInstantOrder,
    required this.onSubscribe,
  });

  final VoidCallback onInstantOrder;
  final VoidCallback onSubscribe;

  @override
  State<ModeSelectionCards> createState() => _ModeSelectionCardsState();
}

class _ModeSelectionCardsState extends State<ModeSelectionCards>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryCtrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    final curved = CurvedAnimation(
      parent: _entryCtrl,
      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
    );
    _fade = curved;
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(curved);
    _entryCtrl.forward();
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PrimaryWaterGlassCard(
          title: 'Instant order',
          subtitle: '20L jar • Morning 7 AM – 12 PM',
          onTap: widget.onInstantOrder,
        ),
        const SizedBox(height: AppSpacing.sm),
        _SecondaryGlassStrip(
          title: 'Subscribe',
          subtitle: 'Daily or alternate morning plan',
          onTap: widget.onSubscribe,
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: const [
            StatusPill(
              label: 'RO + UV',
              tone: StatusPillTone.info,
              icon: Icons.verified_outlined,
            ),
            SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Food-grade 20L jars • Zero deposit',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: ShodashaTheme.muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ],
    );

    if (reduceMotion) return content;

    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: content,
      ),
    );
  }
}

class _PrimaryWaterGlassCard extends StatefulWidget {
  const _PrimaryWaterGlassCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_PrimaryWaterGlassCard> createState() => _PrimaryWaterGlassCardState();
}

class _PrimaryWaterGlassCardState extends State<_PrimaryWaterGlassCard> {
  bool _pressed = false;

  static const _curve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const _duration = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(24);
    return Semantics(
      button: true,
      label: '${widget.title}. ${widget.subtitle}',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.975 : 1.0,
          duration: _duration,
          curve: _curve,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(
                    alpha: _pressed ? 0.20 : 0.14,
                  ),
                  blurRadius: _pressed ? 14 : 22,
                  offset: Offset(0, _pressed ? 4 : 8),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: AnimatedContainer(
                  duration: _duration,
                  curve: _curve,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md + 2,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: _pressed
                          ? [
                              const Color(0xFFBAE6FD).withValues(alpha: 0.92),
                              const Color(0xFF7DD3FC).withValues(alpha: 0.72),
                            ]
                          : [
                              const Color(0xFFE0F2FE).withValues(alpha: 0.92),
                              const Color(0xFFBAE6FD).withValues(alpha: 0.78),
                            ],
                    ),
                    borderRadius: radius,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.92),
                      width: 1.4,
                    ),
                  ),
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: _duration,
                        curve: _curve,
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: _pressed
                                ? [
                                    ShodashaTheme.blue,
                                    const Color(0xFF0369A1),
                                  ]
                                : [
                                    Colors.white.withValues(alpha: 0.85),
                                    const Color(0xFFE0F2FE),
                                  ],
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.90),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: ShodashaTheme.blue.withValues(alpha: 0.16),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.water_drop_rounded,
                          color: _pressed ? Colors.white : ShodashaTheme.blue,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: ShodashaTheme.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: ShodashaTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      AnimatedContainer(
                        duration: _duration,
                        curve: _curve,
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _pressed
                              ? ShodashaTheme.blue
                              : Colors.white.withValues(alpha: 0.88),
                          border: Border.all(
                            color: _pressed
                                ? ShodashaTheme.blue
                                : ShodashaTheme.blue.withValues(alpha: 0.25),
                            width: 1.2,
                          ),
                        ),
                        child: AnimatedSlide(
                          offset: _pressed &&
                                  !MediaQuery.disableAnimationsOf(context)
                              ? const Offset(0.14, 0)
                              : Offset.zero,
                          duration: _duration,
                          curve: _curve,
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                            color:
                                _pressed ? Colors.white : ShodashaTheme.blue,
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
    );
  }
}

class _SecondaryGlassStrip extends StatefulWidget {
  const _SecondaryGlassStrip({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_SecondaryGlassStrip> createState() => _SecondaryGlassStripState();
}

class _SecondaryGlassStripState extends State<_SecondaryGlassStrip> {
  bool _pressed = false;

  static const _curve = Cubic(0.23, 1.0, 0.32, 1.0);
  static const _duration = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(20);
    return Semantics(
      button: true,
      label: '${widget.title}. ${widget.subtitle}',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.98 : 1.0,
          duration: _duration,
          curve: _curve,
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: AnimatedContainer(
                duration: _duration,
                curve: _curve,
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _pressed
                      ? const Color(0xFFE0F2FE).withValues(alpha: 0.85)
                      : Colors.white.withValues(alpha: 0.78),
                  borderRadius: radius,
                  border: Border.all(
                    color: _pressed
                        ? ShodashaTheme.blue.withValues(alpha: 0.35)
                        : Colors.white.withValues(alpha: 0.92),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: ShodashaTheme.blue.withValues(alpha: 0.06),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: _duration,
                      curve: _curve,
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _pressed
                            ? ShodashaTheme.blue
                            : const Color(0xFFE0F2FE),
                      ),
                      child: Icon(
                        Icons.event_repeat_rounded,
                        size: 18,
                        color: _pressed ? Colors.white : ShodashaTheme.blue,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          Text(
                            widget.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedSlide(
                      offset: _pressed &&
                              !MediaQuery.disableAnimationsOf(context)
                          ? const Offset(0.14, 0)
                          : Offset.zero,
                      duration: _duration,
                      curve: _curve,
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color:
                            _pressed ? ShodashaTheme.blue : ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
