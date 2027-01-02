import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart' show rupees;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../route_controller.dart';
import 'vendor_route_timeline.dart';

/// Sleek, zero-nag bottom sheet for optional vendor-initiated WhatsApp receipts.
/// Vendors can 1-tap Send (launches pre-filled WhatsApp from Vendor's own number
/// and clears the row), swipe/tap X to ignore one, or tap "Clear all".
Future<void> showVendorWhatsappReceiptsSheet(
  BuildContext context, {
  required RouteController controller,
  required String vendorName,
  required String vendorPhone,
}) {
  return showAppSheet<void>(
    context: context,
    builder: (ctx) => _VendorWhatsappReceiptsSheet(
      controller: controller,
      vendorName: vendorName,
      vendorPhone: vendorPhone,
    ),
  );
}

class _VendorWhatsappReceiptsSheet extends StatelessWidget {
  const _VendorWhatsappReceiptsSheet({
    required this.controller,
    required this.vendorName,
    required this.vendorPhone,
  });

  final RouteController controller;
  final String vendorName;
  final String vendorPhone;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AppSheet(
      title: 'WhatsApp receipts',
      onClose: () => Navigator.of(context).pop(),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final items = controller.pendingWhatsappReceipts;
          if (items.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LiquidGlassIcon(
                    icon: Icons.check_circle_outline_rounded,
                    color: ShodashaTheme.success,
                    size: 52,
                    iconSize: 26,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'All caught up',
                    style: ShodashaType.titleOf(context),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'No pending WhatsApp receipts for today.',
                    style: ShodashaType.microOf(context),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          }

          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Today's deliveries · Optional",
                        style: ShodashaType.microOf(context),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          controller.markWhatsappReceipts(
                            items.map((s) => s.id).toList(growable: false),
                            'dismissed',
                          ),
                        );
                        Navigator.of(context).pop();
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Clear all'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, idx) {
                      final stop = items[idx];
                      final deliveredIst = formatVendorIstTime(stop.syncedAt);
                      final parts = <String>[
                        if (deliveredIst.isNotEmpty) deliveredIst,
                        '${stop.fullsExpected} ${stop.fullsExpected == 1 ? 'can' : 'cans'}',
                        if (stop.cashCollectedPaise > 0)
                          rupees(stop.cashCollectedPaise),
                      ];
                      return Dismissible(
                        key: ValueKey('wa_receipt_${stop.id}'),
                        direction: DismissDirection.horizontal,
                        onDismissed: (_) {
                          HapticFeedback.selectionClick();
                          unawaited(
                            controller.markWhatsappReceipts(
                              [stop.id],
                              'dismissed',
                            ),
                          );
                        },
                        child: AnimatedContainer(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          curve: AppMotion.easeOut,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: ShodashaTheme.surfaceElevatedOf(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: ShodashaTheme.borderOf(context),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      stop.customerName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ShodashaType.bodyBoldOf(context),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      parts.join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ShodashaType.microOf(context)
                                          .copyWith(
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Material(
                                color: ShodashaTheme.successTintOf(context),
                                borderRadius: BorderRadius.circular(999),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    unawaited(
                                      controller.markWhatsappReceipts(
                                        [stop.id],
                                        'sent',
                                      ),
                                    );
                                    unawaited(
                                      launchVendorDeliveryWhatsApp(
                                        context,
                                        customerName: stop.customerName,
                                        customerPhone: stop.customerPhone,
                                        fullsDelivered: stop.fullsExpected,
                                        emptiesReturned: stop.emptiesExpected,
                                        cashCollectedPaise:
                                            stop.cashCollectedPaise,
                                        senderName: vendorName.isNotEmpty
                                            ? vendorName
                                            : 'Vendor',
                                        senderPhone: vendorPhone,
                                        senderRoleLabel: 'Vendor',
                                        deliveredTimeLabel: deliveredIst,
                                      ),
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.chat_rounded,
                                          size: 16,
                                          color: ShodashaTheme.successInkOf(
                                            context,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Send',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: ShodashaTheme.successInkOf(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  unawaited(
                                    controller.markWhatsappReceipts(
                                      [stop.id],
                                      'dismissed',
                                    ),
                                  );
                                },
                                tooltip: 'Ignore',
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
