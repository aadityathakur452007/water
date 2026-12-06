import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

/// Modal bottom sheet shown when a customer taps Order while an active
/// delivery is already incoming. No auto-dismiss timer — stays open until
/// the user tracks the order, calls the vendor, or dismisses the sheet.
Future<void> showIncomingOrderSheet({
  required BuildContext context,
  required String statusLine,
  String? orderSummary,
  required VoidCallback onTrackOrder,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.44),
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 280),
      reverseDuration: Duration(milliseconds: 200),
      curve: Cubic(0.23, 1.0, 0.32, 1.0),
    ),
    builder: (ctx) => _IncomingOrderSheet(
      statusLine: statusLine,
      orderSummary: orderSummary,
      onTrackOrder: () {
        Navigator.of(ctx).pop();
        onTrackOrder();
      },
    ),
  );
}

class _IncomingOrderSheet extends StatefulWidget {
  const _IncomingOrderSheet({
    required this.statusLine,
    required this.onTrackOrder,
    this.orderSummary,
  });

  final String statusLine;
  final String? orderSummary;
  final VoidCallback onTrackOrder;

  @override
  State<_IncomingOrderSheet> createState() => _IncomingOrderSheetState();
}

class _IncomingOrderSheetState extends State<_IncomingOrderSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  bool _trackPressed = false;
  bool _callPressed = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _callVendor() async {
    HapticFeedback.lightImpact();
    final digits = kSupportPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri(scheme: 'tel', path: digits);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPad = viewBottom > 20 ? viewBottom : 20.0;

    return Container(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          stops: [0.0, 0.42],
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x260F172A),
            blurRadius: 28,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 10, 20, bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (reduceMotion)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: ShodashaTheme.blue,
                            shape: BoxShape.circle,
                          ),
                        )
                      else
                        FadeTransition(
                          opacity: Tween<double>(
                            begin: 0.35,
                            end: 1.0,
                          ).animate(_pulseCtrl),
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: ShodashaTheme.blue,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      const SizedBox(width: 6),
                      const Text(
                        'Order incoming',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.blue,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close',
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: ShodashaTheme.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Order is already incoming',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.35,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Wait for your current delivery to arrive before placing another order.',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFF475569),
                height: 1.38,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F9FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFBAE6FD)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: ShodashaTheme.blue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.local_shipping_outlined,
                      size: 19,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.orderSummary != null &&
                            widget.orderSummary!.isNotEmpty) ...[
                          Text(
                            widget.orderSummary!,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        Text(
                          widget.statusLine,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF334155),
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _trackPressed = true),
              onTapCancel: () => setState(() => _trackPressed = false),
              onTapUp: (_) => setState(() => _trackPressed = false),
              onTap: () {
                HapticFeedback.lightImpact();
                widget.onTrackOrder();
              },
              child: AnimatedScale(
                scale: _trackPressed && !reduceMotion ? 0.97 : 1.0,
                duration: Duration(milliseconds: _trackPressed ? 100 : 160),
                curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                child: Container(
                  width: double.infinity,
                  height: 50,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: const LinearGradient(
                      colors: [ShodashaTheme.blue, Color(0xFF0284C7)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: ShodashaTheme.blue.withValues(alpha: 0.28),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.near_me_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Track order',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _callPressed = true),
              onTapCancel: () => setState(() => _callPressed = false),
              onTapUp: (_) => setState(() => _callPressed = false),
              onTap: _callVendor,
              child: AnimatedScale(
                scale: _callPressed && !reduceMotion ? 0.97 : 1.0,
                duration: Duration(milliseconds: _callPressed ? 100 : 160),
                curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                child: Container(
                  width: double.infinity,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  alignment: Alignment.center,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.call_outlined,
                        size: 17,
                        color: ShodashaTheme.blue,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Call vendor',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.blue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
