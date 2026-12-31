// Frozen bill view for one order. Every amount comes from the server; the
// client never recomputes a total or hides previous dues / payments.

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show kSupportPhone;

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_card.dart';
import '../../shared/ui/status_pill.dart';
import 'orders_controller.dart';

class BillScreen extends StatelessWidget {
  const BillScreen({super.key, required this.order});

  final Order order;

  /// Bill share = secondary wa.me link (never a post-purchase primary).
  Future<void> _share(BuildContext context, Order o) async {
    final text = 'Shodasha #${o.id} • ${formatRupees(o.totalPaise)}';
    final digits = kSupportPhone.replaceAll(RegExp(r'\D'), '');
    final uri = Uri.parse(
      'https://wa.me/$digits?text=${Uri.encodeComponent(text)}',
    );
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(ordersStringsHi['whatsappFail']!)));
    }
  }

  String get _orderRef {
    final id = order.id.trim();
    return id.length > 8 ? id.substring(0, 8).toUpperCase() : id;
  }

  @override
  Widget build(BuildContext context) {
    final o = order;
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                SkyWaterPageHeader(
                  title: 'Bill',
                  subtitle: '#$_orderRef',
                  showBack: true,
                ),
                Expanded(
                  child: Scrollbar(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        0,
                        24,
                        MediaQuery.viewPaddingOf(context).bottom + 24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (o.refundPending) ...[
                            AppCard(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              color: ShodashaTheme.blueTintOf(context),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline_rounded,
                                    size: 20,
                                    color: accent,
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      '${ordersStringsHi['refundPending']!} • '
                                      '${formatRupees(o.refundAmountPaise)}',
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.35,
                                        fontWeight: FontWeight.w600,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),
                          ],
                          AppCard(
                            child: Column(
                              children: [
                                _Line(
                                  label: o.itemSummary.trim().isNotEmpty
                                      ? o.itemSummary.trim()
                                      : '20L Water Container',
                                  amount: formatRupees(o.waterBillPaise),
                                ),
                                _Line(
                                  label: 'Jar deposit',
                                  amount: formatRupees(o.depositDuePaise),
                                ),
                                if (o.capChargePaise > 0)
                                  _Line(
                                    label: 'Cap charge',
                                    amount: formatRupees(o.capChargePaise),
                                  ),
                                if (o.prevDuesPaise != 0)
                                  _Line(
                                    label: 'Previous dues',
                                    amount: formatRupees(o.prevDuesPaise),
                                  ),
                                if (o.paymentsPaise != 0)
                                  _Line(
                                    label: 'Payment received',
                                    amount: '−${formatRupees(o.paymentsPaise)}',
                                  ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: AppSpacing.md,
                                  ),
                                  child: Divider(
                                    height: 1,
                                    color: ShodashaTheme.borderOf(context),
                                  ),
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Total',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: ink,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      formatRupees(o.totalPaise),
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        color: ink,
                                        letterSpacing: -0.4,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.md),
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  runSpacing: AppSpacing.xs,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    StatusPill(
                                      label: o.paymentLabel,
                                      tone: o.isPaid
                                          ? StatusPillTone.success
                                          : o.paymentStatus == 'partial_dues'
                                          ? StatusPillTone.warning
                                          : StatusPillTone.neutral,
                                      icon: o.isPaid
                                          ? Icons.check_circle_outline
                                          : Icons.payments_outlined,
                                    ),
                                    Text(
                                      o.state == OrderState.delivered
                                          ? 'Bill frozen at delivery'
                                          : 'Final bill is confirmed after delivery',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: muted,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (o.prevDuesPaise > 0) ...[
                            const SizedBox(height: AppSpacing.md),
                            Text(
                              ordersStringsHi['duesNote']!,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.45,
                                color: muted,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                          const SizedBox(height: AppSpacing.lg),
                          AppButton(
                            label: ordersStringsHi['whatsappHelp']!,
                            kind: AppButtonKind.secondary,
                            icon: Icons.chat_outlined,
                            onPressed: () => _share(context, o),
                          ),
                        ],
                      ),
                    ),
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

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.amount});

  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: ShodashaTheme.mutedOf(context),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            amount,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
        ],
      ),
    );
  }
}
