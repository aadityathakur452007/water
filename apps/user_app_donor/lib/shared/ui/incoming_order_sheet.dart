import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';

/// Modal bottom sheet shown when a customer taps Order while an active
/// delivery is already incoming. No auto-dismiss timer — stays open until
/// the user tracks the order, calls the vendor, or dismisses the sheet.
Future<void> showIncomingOrderSheet({
  required BuildContext context,
  required String statusLine,
  String? orderSummary,
  required VoidCallback onTrackOrder,
}) {
  return showAppSheet<void>(
    context: context,
    expandable: false,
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

class _IncomingOrderSheetState extends State<_IncomingOrderSheet> {
  Future<void> _callVendor() async {
    HapticFeedback.lightImpact();
    final digits = kSupportPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri(scheme: 'tel', path: digits);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return AppSheet(
      showHandle: true,
      onClose: () => Navigator.of(context).pop(),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppButton(
            label: 'Track order',
            icon: AppIcons.navigate,
            kind: AppButtonKind.primary,
            onPressed: widget.onTrackOrder,
          ),
          const SizedBox(height: 8),
          AppButton(
            label: 'Call vendor',
            icon: AppIcons.phone,
            kind: AppButtonKind.secondary,
            onPressed: _callVendor,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order is already incoming',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.35,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: 14),
          InkSurface(
            padding: const EdgeInsets.all(14),
            borderRadius: BorderRadius.circular(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DewBeadSurface(
                  tone: AppGlassTone.blue,
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                  padding: EdgeInsets.all(8),
                  shadowEnabled: false,
                  child: AppIcon(
                    AppIcons.truck,
                    size: 18,
                    color: Colors.white,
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
        ],
      ),
    );
  }
}
