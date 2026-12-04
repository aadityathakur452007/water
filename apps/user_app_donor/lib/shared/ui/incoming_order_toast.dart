import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';

/// High-end double-bezel gradient toast shown when a customer taps Order while
/// an active delivery is already incoming. Features `shadcn_ui` badge/button
/// styling, tap-scale feedback, swipe/cross dismissal, and an animated 5s
/// countdown progress bar.
OverlayEntry showIncomingOrderToast({
  required BuildContext context,
  required String statusLine,
  required VoidCallback onTrackOrder,
}) {
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _IncomingOrderToastOverlay(
      statusLine: statusLine,
      onTrackOrder: () {
        entry.remove();
        onTrackOrder();
      },
      onDismiss: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
  return entry;
}

class _IncomingOrderToastOverlay extends StatefulWidget {
  const _IncomingOrderToastOverlay({
    required this.statusLine,
    required this.onTrackOrder,
    required this.onDismiss,
  });

  final String statusLine;
  final VoidCallback onTrackOrder;
  final VoidCallback onDismiss;

  @override
  State<_IncomingOrderToastOverlay> createState() =>
      _IncomingOrderToastOverlayState();
}

class _IncomingOrderToastOverlayState extends State<_IncomingOrderToastOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late final AnimationController _progressCtrl;
  bool _trackPressed = false;
  bool _callPressed = false;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..forward();

    _progressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          _dismiss();
        }
      })
      ..forward();
  }

  Future<void> _dismiss() async {
    if (!mounted) return;
    await _enterCtrl.reverse();
    if (mounted) widget.onDismiss();
  }

  Future<void> _callVendor() async {
    HapticFeedback.lightImpact();
    final digits = kSupportPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri(scheme: 'tel', path: digits);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _progressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final curve = CurvedAnimation(
      parent: _enterCtrl,
      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Positioned(
      left: 16,
      right: 16,
      bottom: bottomInset + 96,
      child: ShadTheme(
        data: ShadThemeData(
          brightness: Brightness.light,
          colorScheme: const ShadBlueColorScheme.light(),
        ),
        child: Material(
          color: Colors.transparent,
          child: Dismissible(
            key: const ValueKey('incoming-order-toast'),
            direction: DismissDirection.horizontal,
            onDismissed: (_) => widget.onDismiss(),
            child: FadeTransition(
              opacity: reduceMotion ? const AlwaysStoppedAnimation(1.0) : curve,
              child: SlideTransition(
                position: reduceMotion
                    ? const AlwaysStoppedAnimation(Offset.zero)
                    : Tween<Offset>(
                        begin: const Offset(0, 0.25),
                        end: Offset.zero,
                      ).animate(curve),
                child: ScaleTransition(
                  scale: reduceMotion
                      ? const AlwaysStoppedAnimation(1.0)
                      : Tween<double>(begin: 0.94, end: 1.0).animate(curve),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      color: Colors.white.withValues(alpha: 0.65),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.92),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: ShodashaTheme.blue.withValues(alpha: 0.16),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFFE0F2FE),
                              Color(0xFFFFFFFF),
                            ],
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                10,
                                12,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      ShadBadge.secondary(
                                        backgroundColor: ShodashaTheme.blue
                                            .withValues(alpha: 0.12),
                                        foregroundColor: ShodashaTheme.blue,
                                        child: const Text('Order incoming'),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        onPressed: _dismiss,
                                        tooltip: 'Close',
                                        constraints: const BoxConstraints(
                                          minWidth: 36,
                                          minHeight: 36,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: ShodashaTheme.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Order is already incoming — wait for it',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.2,
                                      color: ShodashaTheme.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    widget.statusLine,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF475569),
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      GestureDetector(
                                        onTapDown: (_) => setState(
                                          () => _trackPressed = true,
                                        ),
                                        onTapCancel: () => setState(
                                          () => _trackPressed = false,
                                        ),
                                        onTapUp: (_) => setState(
                                          () => _trackPressed = false,
                                        ),
                                        child: AnimatedScale(
                                          scale: _trackPressed && !reduceMotion
                                              ? 0.96
                                              : 1.0,
                                          duration: const Duration(
                                            milliseconds: 100,
                                          ),
                                          child: ShadButton(
                                            height: 36,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                            ),
                                            backgroundColor: ShodashaTheme.blue,
                                            onPressed: () {
                                              HapticFeedback.lightImpact();
                                              widget.onTrackOrder();
                                            },
                                            child: const Text('Track order'),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      GestureDetector(
                                        onTapDown: (_) => setState(
                                          () => _callPressed = true,
                                        ),
                                        onTapCancel: () => setState(
                                          () => _callPressed = false,
                                        ),
                                        onTapUp: (_) => setState(
                                          () => _callPressed = false,
                                        ),
                                        child: AnimatedScale(
                                          scale: _callPressed && !reduceMotion
                                              ? 0.96
                                              : 1.0,
                                          duration: const Duration(
                                            milliseconds: 100,
                                          ),
                                          child: ShadButton.outline(
                                            height: 36,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            onPressed: _callVendor,
                                            child: const Text('Call vendor'),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // Animated countdown progress bar
                            AnimatedBuilder(
                              animation: _progressCtrl,
                              builder: (_, _) => FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: (1.0 - _progressCtrl.value).clamp(
                                  0.0,
                                  1.0,
                                ),
                                child: Container(
                                  height: 3,
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(0xFF38BDF8),
                                        ShodashaTheme.blue,
                                      ],
                                    ),
                                  ),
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
    );
  }
}
