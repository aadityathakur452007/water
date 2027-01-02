// Stop detail: emerald liquid-glass snapshot + explicit action hierarchy +
// bottom-sheet RTO & Rider Cancel OTP flows.

import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import '../route/widgets/vendor_route_timeline.dart'
    show formatVendorIstTime, launchVendorDeliveryWhatsApp;
import '../sync/sync_controller.dart';
import '../tracking/assign_rider_sheet.dart';
import '../tracking/fleet_map_sheet.dart';
import '../tracking/rider_live_card.dart';
import '../tracking/tracking_controller.dart';
import '../tracking/tracking_models.dart';
import 'handover_sheet.dart';
import 'stops_controller.dart';

class StopDetailScreen extends StatefulWidget {
  const StopDetailScreen({
    super.key,
    required this.controller,
    required this.stopId,
    required this.stopLabel,
    this.jarsHeld,
    this.outbox,
    this.tracking,
    this.onCompleted,
  });

  final StopsController controller;
  final String stopId;
  final String stopLabel;
  final int? jarsHeld;
  final SyncController? outbox;
  final VendorTrackingController? tracking;
  final VoidCallback? onCompleted;

  @override
  State<StopDetailScreen> createState() => _StopDetailScreenState();
}

class _StopDetailScreenState extends State<StopDetailScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  String _vendorName = '';
  String _vendorPhone = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load(widget.stopId);
    unawaited(_loadVendorProfile());
  }

  Future<void> _loadVendorProfile() async {
    try {
      final me = await widget.controller.api.me();
      if (!mounted) return;
      setState(() {
        _vendorName = (me['name'] ?? '').toString().trim();
        _vendorPhone = (me['phone'] ?? '').toString().trim();
      });
    } catch (_) {
      // Non-fatal: WhatsApp confirmation still works without vendor phone.
    }
  }

  void _onChange() {
    if (!mounted) return;
    final notice = widget.controller.notice;
    if (notice != null) {
      final isError = widget.controller.noticeIsError ||
          notice.toLowerCase().contains('fail') ||
          notice.toLowerCase().contains('error');
      widget.controller.clearNotice();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showAppToast(
          context,
          notice,
          tone: isError ? AppToastTone.error : AppToastTone.success,
        );
      });
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _call(String phone) async {
    final uri = Uri.parse('tel:$phone');
    await launchUrl(uri);
  }

  Future<void> _navigate({
    required String address,
    double? lat,
    double? lng,
  }) async {
    final Uri uri;
    if (lat != null && lng != null) {
      uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
      );
    } else {
      uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}',
      );
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  bool _hasCallablePhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    final local =
        digits.length > 10 ? digits.substring(digits.length - 10) : digits;
    return RegExp(r'^[6-9]\d{9}$').hasMatch(local);
  }

  Future<void> _openAssignRider(
    BuildContext context,
    StopsController c,
    String? currentRiderId,
  ) async {
    final assigned = await showAssignRiderSheet(
      context: context,
      api: c.api,
      stopId: widget.stopId,
      currentRiderId: currentRiderId,
      tracking: widget.tracking,
      onAssign: (riderId) => c.assignRider(
        stopId: widget.stopId,
        riderId: riderId,
      ),
    );
    if (assigned) {
      widget.onCompleted?.call();
    }
  }

  Widget _riderAssignmentSection(
    Map<String, dynamic> s,
    StopsController c, {
    required String riderName,
    required bool stopDone,
    required bool stopFailed,
    required bool isCancelled,
  }) {
    final riderId = (s['rider_id'] ?? '').toString();
    final canAssign = !stopDone && !stopFailed && !isCancelled;

    Widget buildCard(VendorLiveRider? liveRider) {
      final hasRider = riderName.isNotEmpty || riderId.isNotEmpty;
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ShodashaTheme.surfaceOf(context),
          border: Border.all(color: ShodashaTheme.borderOf(context)),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
        child: Row(
          children: [
            Icon(
              Icons.two_wheeler_rounded,
              size: 20,
              color: ShodashaTheme.successInkOf(context),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          hasRider
                              ? (riderName.isNotEmpty
                                  ? riderName
                                  : (liveRider?.riderName ?? 'Assigned Rider'))
                              : vtr('कोई राइडर असाइन नहीं', 'No rider assigned'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.inkOf(context),
                          ),
                        ),
                      ),
                      if (liveRider != null) ...[
                        const SizedBox(width: 8),
                        RiderFreshnessBadge(freshness: liveRider.freshness),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    liveRider != null
                        ? '${liveRider.ageLabel}${liveRider.speedMps != null ? ' · ${(liveRider.speedMps! * 3.6).toStringAsFixed(0)} km/h' : ''}'
                        : hasRider
                            ? 'Assigned to this delivery'
                            : 'Assign one of your riders to track live delivery progress',
                    style: TextStyle(
                      fontSize: 12,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                  ),
                ],
              ),
            ),
            if (liveRider != null && widget.tracking != null)
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => VendorFleetMapScreen(
                      controller: widget.tracking!,
                      initialRiderId: liveRider.riderId,
                    ),
                  ),
                ),
                child: const Text('Track'),
              ),
            if (canAssign)
              TextButton(
                onPressed: c.submitting
                    ? null
                    : () => _openAssignRider(
                          context,
                          c,
                          riderId.isNotEmpty ? riderId : liveRider?.riderId,
                        ),
                child: Text(hasRider ? 'Change' : 'Assign'),
              ),
          ],
        ),
      );
    }

    final tracking = widget.tracking;
    if (tracking == null) return buildCard(null);
    return ListenableBuilder(
      listenable: tracking,
      builder: (_, _) {
        VendorLiveRider? live = tracking.riderById(riderId);
        if (live == null && riderName.isNotEmpty) {
          for (final r in tracking.riders) {
            if (r.riderName.toLowerCase() == riderName.toLowerCase()) {
              live = r;
              break;
            }
          }
        }
        return buildCard(live);
      },
    );
  }

  Future<void> _openMoreActionsSheet(
    BuildContext context,
    StopsController c,
  ) async {
    final choice = await showAppSheet<String>(
      context: context,
      expandable: false,
      builder: (sCtx) => AppSheet(
        title: 'Stop actions',
        onClose: () => Navigator.of(sCtx).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: ShodashaTheme.blueTintOf(sCtx),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: ShodashaTheme.blueAccentOf(sCtx).withValues(alpha: 0.35),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(
                  Icons.vpn_key_outlined,
                  color: ShodashaTheme.blueAccentOf(sCtx),
                ),
                title: Text(
                  vtr(
                    'राइडर कैंसिलेशन OTP जारी करें',
                    'Issue Rider Cancellation OTP',
                  ),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.blueAccentOf(sCtx),
                  ),
                ),
                subtitle: Text(
                  '4-digit code if rider needs to cancel at door',
                  style: TextStyle(color: ShodashaTheme.inkSecondaryOf(sCtx)),
                ),
                onTap: () => Navigator.of(sCtx).pop('cancel_otp'),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Material(
              color: ShodashaTheme.dangerTintOf(sCtx),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: ShodashaTheme.dangerInkOf(sCtx).withValues(alpha: 0.35),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(
                  Icons.report_problem_outlined,
                  color: ShodashaTheme.dangerInkOf(sCtx),
                ),
                title: Text(
                  vtr('समस्या दर्ज करें (RTO)', 'Report Issue (RTO)'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.dangerInkOf(sCtx),
                  ),
                ),
                subtitle: Text(
                  'Door locked, unreachable, or refused delivery',
                  style: TextStyle(color: ShodashaTheme.inkSecondaryOf(sCtx)),
                ),
                onTap: () => Navigator.of(sCtx).pop('rto'),
              ),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'cancel_otp') {
      await _issueCancelOtp(context, c);
    } else if (choice == 'rto') {
      await _showFailSheet(context, c);
    }
  }

  Future<void> _postCash(StopsController c, int amountPaise) async {
    final orderId = (c.stop?['order_id'] ?? '') as String;
    final due = orderId.isNotEmpty ? await c.amountDue(orderId) : null;
    final amount = (due != null && due > 0) ? due : amountPaise;
    final ok = await c.postCash(stopId: widget.stopId, amountPaise: amount);
    if (!ok && c.lastWasNetwork && widget.outbox != null) {
      final triple = c.stop?['triple'];
      if (triple is Map<String, dynamic>) {
        await widget.outbox!.enqueue(
          stopId: widget.stopId,
          triple: {...triple, 'version': c.version},
          cashAmountPaise: amount,
        );
      }
    }
  }

  Future<void> _showFailSheet(BuildContext context, StopsController c) async {
    String selectedReason = 'DOOR_LOCKED';
    final noteCtrl = TextEditingController();
    final reasons = [
      ('DOOR_LOCKED', vtr('घर बंद है', 'Door locked')),
      ('CUSTOMER_UNREACHABLE', vtr('फोन नहीं उठाया', 'Customer unreachable')),
      ('CUSTOMER_REFUSED', vtr('ग्राहक ने मना किया', 'Customer refused')),
      ('INCORRECT_ADDRESS', vtr('पता नहीं मिला', 'Incorrect address')),
      (
        'RESCHEDULE_REQUESTED',
        vtr('बाद में डिलीवरी चाहिए', 'Reschedule requested'),
      ),
    ];

    final confirmed = await showAppSheet<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => AppSheet(
          title: vtr('डिलीवरी समस्या (RTO)', 'Delivery issue (RTO)'),
          onClose: () => Navigator.of(ctx).pop(false),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select why this delivery could not be completed:',
                style: TextStyle(
                  fontSize: 13.5,
                  color: ShodashaTheme.mutedOf(ctx),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              for (final r in reasons)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: selectedReason == r.$1
                        ? ShodashaTheme.dangerTintOf(ctx)
                        : ShodashaTheme.bgOf(ctx),
                    shape: RoundedRectangleBorder(
                      side: BorderSide(
                        color: selectedReason == r.$1
                            ? ShodashaTheme.dangerInkOf(
                                ctx,
                              ).withValues(alpha: 0.45)
                            : ShodashaTheme.borderOf(ctx),
                      ),
                      borderRadius:
                          BorderRadius.circular(ShodashaTheme.radiusSm),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () =>
                          setSheetState(() => selectedReason = r.$1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                r.$2,
                                style: TextStyle(
                                  fontWeight: selectedReason == r.$1
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selectedReason == r.$1
                                      ? ShodashaTheme.dangerInkOf(ctx)
                                      : ShodashaTheme.inkOf(ctx),
                                ),
                              ),
                            ),
                            if (selectedReason == r.$1)
                              Icon(
                                Icons.check_circle_rounded,
                                size: 18,
                                color: ShodashaTheme.dangerInkOf(ctx),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.xs),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'e.g. Called 3 times, gate locked',
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: vtr('RTO दर्ज करें', 'Mark RTO'),
                kind: AppButtonKind.danger,
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
              const SizedBox(height: AppSpacing.xs),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && context.mounted) {
      final ok = await c.failStop(
        stopId: widget.stopId,
        reasonCode: selectedReason,
        note: noteCtrl.text.trim(),
      );
      if (ok && context.mounted) {
        await c.load(widget.stopId);
      }
    }
    noteCtrl.dispose();
  }

  Future<void> _issueCancelOtp(BuildContext context, StopsController c) async {
    try {
      final res = await c.issueCancelOtp(widget.stopId);
      final otp = res['cancel_otp']?.toString() ?? '';
      if (!context.mounted) return;
      await showAppSheet<void>(
        context: context,
        builder: (ctx) => AppSheet(
          title: vtr('राइडर कैंसिलेशन OTP', 'Rider cancellation OTP'),
          onClose: () => Navigator.of(ctx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                vtr(
                  'राइडर को यह 4-अंकीय OTP दें। राइडर इस OTP को अपने ऐप में दर्ज करके ही ऑर्डर रद्द कर सकेगा।',
                  'Share this 4-digit OTP with the rider. They must enter it in their app to cancel this delivery.',
                ),
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: ShodashaTheme.inkSecondaryOf(ctx),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.successTintOf(ctx),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                    border: Border.all(
                      color: ShodashaTheme.successInkOf(
                        ctx,
                      ).withValues(alpha: 0.35),
                    ),
                  ),
                  child: SelectableText(
                    otp,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 8,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: ShodashaTheme.successInkOf(ctx),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: Text(
                  vtr('यह OTP 10 मिनट के लिए मान्य है', 'Valid for 10 minutes'),
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.mutedOf(ctx),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              AppGradientButton(
                label: vtr('समझ गया', 'Done'),
                icon: Icons.check_rounded,
                onTap: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        showAppToast(
          context,
          e is ApiException
              ? e.message
              : e.toString().replaceFirst('Exception: ', ''),
          tone: AppToastTone.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 220),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: widget.stopLabel,
                  showBack: true,
                ),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(StopsController c) {
    if (c.state == StopDetailState.loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
        children: const [
          ShimmerSkeleton(height: 140, radius: 22),
          SizedBox(height: 12),
          ShimmerSkeleton(height: 82),
          SizedBox(height: 16),
          ShimmerSkeleton(height: 52),
        ],
      );
    }
    if (c.state == StopDetailState.error ||
        c.state == StopDetailState.offline) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiquidGlassIcon(
                icon: Icons.cloud_off_rounded,
                size: 60,
                iconSize: 28,
                color: ShodashaTheme.mutedOf(context),
              ),
              const SizedBox(height: 12),
              Text(
                c.error ?? vtr('स्टॉप लोड नहीं हुआ', 'Could not load stop'),
                textAlign: TextAlign.center,
                style: TextStyle(color: ShodashaTheme.inkSecondaryOf(context)),
              ),
              const SizedBox(height: 16),
              AppButton(
                label: vtr('फिर से कोशिश करें', 'Try again'),
                kind: AppButtonKind.primary,
                expand: false,
                onPressed: () => c.load(widget.stopId),
              ),
            ],
          ),
        ),
      );
    }

    final s = c.stop ?? {};
    final name =
        (s['customer_name'] ?? s['customer_id'] ?? 'Customer') as String;
    final phone = (s['customer_phone'] ?? '') as String;
    final address = (s['address_text'] ?? s['address'] ?? '') as String;
    final fullsExp = (s['fulls_exp'] as num?)?.toInt() ?? 0;
    final emptiesExp = (s['empties_exp'] as num?)?.toInt() ?? 0;
    final totalPaise = (s['total'] as num?)?.toInt() ??
        (s['cash_due'] as num?)?.toInt() ??
        0;
    final paymentMode = (s['payment_mode'] ?? 'cod') as String;
    final paymentStatus = (s['payment_status'] ?? 'unpaid') as String;
    final isSubscription = (s['is_subscription'] as bool?) ?? false;
    final isAdvancePaid = (s['is_advance_paid'] as bool?) ?? false;
    final isPaid =
        paymentStatus == 'paid_upi' || paymentStatus == 'paid_cash';
    final isPartial = paymentStatus == 'partial_dues';
    final isLinkSent = paymentStatus == 'link_sent';
    final paidSum = (s['paid_sum'] as num?)?.toInt() ?? 0;
    final tripleMap = s['triple'] is Map ? (s['triple'] as Map) : const {};
    final podMap =
        tripleMap['pod'] is Map ? (tripleMap['pod'] as Map) : const {};
    final cashCollectedPaise =
        ((podMap['cash'] ?? tripleMap['cash'] ?? s['cash_collected']) as num?)
                ?.toInt() ??
            0;
    final unpaidToday = s['unpaid_today'] == true ||
        tripleMap['unpaid_today'] == true ||
        paymentStatus == 'unpaid_udhaar';
    final serverAmountDue = (s['amount_due'] as num?)?.toInt();
    final orderAmountDue = (s['order_amount_due'] as num?)?.toInt();
    final pastDues = (s['past_dues'] as num?)?.toInt() ?? 0;
    final stopDone = (s['status'] ?? '') == 'done';
    final stopFailed = (s['status'] ?? '') == 'failed';
    final isCancelled = (s['order_state'] ?? '') == 'cancelled' ||
        (s['status'] ?? '') == 'cancelled';
    int remaining() {
      if (stopDone ||
          stopFailed ||
          isCancelled ||
          unpaidToday ||
          isPaid ||
          isLinkSent ||
          isSubscription ||
          isAdvancePaid) {
        return 0;
      }
      if (serverAmountDue != null) {
        return serverAmountDue < 0 ? 0 : serverAmountDue;
      }
      if (!isPartial) return totalPaise;
      final left = totalPaise - paidSum;
      return left > 0 ? left : 0;
    }

    final remainingPaise = remaining();
    final cashDue = remainingPaise;
    final riderName = (s['rider_name'] ?? '').toString();
    final tripleDone = s['triple'] is Map;
    final orderLabel = orderStateLabelHi((s['order_state'] ?? '') as String);
    final held = (s['held'] as num?)?.toInt();
    final deposit = (s['deposit_balance'] as num?)?.toInt();
    final dues = (s['dues'] as num?)?.toInt();
    final holdBlocked = (s['hold_blocked'] as bool?) ?? false;
    final windowStart = (s['window_start'] ?? '') as String;
    final instructions = (s['instructions'] ?? '') as String;
    final items = (s['items'] is List)
        ? (s['items'] as List)
            .whereType<Map<String, dynamic>>()
            .map((e) => '${e['qty'] ?? 0} ${e['sku'] ?? ''}'.trim())
            .where((e) => e.isNotEmpty && e != '0')
            .join(' • ')
        : '';

    return PrimaryScrollController(
      controller: _scrollCtrl,
      child: Scrollbar(
        controller: _scrollCtrl,
        child: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            24,
            4,
            24,
            BottomPadding.of(context, minimum: 28),
          ),
          children: [
            LiquidGlassCard(
              tinted: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    stopDone && unpaidToday
                        ? 'Customer did not pay today (Udhaar)'
                        : stopDone && cashCollectedPaise > 0
                            ? (riderName.isNotEmpty
                                ? 'Rider ($riderName) collected ${rupees(cashCollectedPaise)}'
                                : 'Cash collected ${rupees(cashCollectedPaise)}')
                        : isPaid
                            ? (totalPaise > 0
                                ? '${paymentMode.toUpperCase()} · Paid ${rupees(totalPaise)}'
                                : '${paymentMode.toUpperCase()} · Paid')
                            : isAdvancePaid
                                ? 'Advance paid · ₹0 cash at door'
                                : isSubscription
                                    ? 'Monthly plan · Billed at month-end'
                                    : isLinkSent
                                        ? '${paymentMode.toUpperCase()} · UPI link sent, verify'
                                        : remainingPaise > 0
                                            ? (pastDues > 0 && (orderAmountDue ?? 0) > 0
                                                ? '${paymentMode.toUpperCase()} · Collect ${rupees(remainingPaise)} (${rupees(orderAmountDue!)} + ${rupees(pastDues)} dues)'
                                                : '${paymentMode.toUpperCase()} · Collect ${rupees(remainingPaise)}')
                                            : '${paymentMode.toUpperCase()} · ₹0 due',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ShodashaTheme.successInkOf(context),
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (address.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      address,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: ShodashaTheme.inkSecondaryOf(context),
                      ),
                    ),
                  ],
                  if (windowStart.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Window: $windowStart',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _StopStatPill(
                        icon: Icons.water_drop_outlined,
                        label: '$fullsExp jars out',
                      ),
                      _StopStatPill(
                        icon: Icons.recycling_outlined,
                        label: '$emptiesExp empties back',
                      ),
                      if (held != null && held > 0)
                        _StopStatPill(
                          icon: Icons.inventory_2_outlined,
                          label: '$held held',
                        ),
                      if (dues != null && dues > 0)
                        _StopStatPill(
                          icon: Icons.account_balance_wallet_outlined,
                          label: '${rupees(dues)} past due',
                        ),
                      if (deposit != null && deposit > 0)
                        _StopStatPill(
                          icon: Icons.savings_outlined,
                          label: '${rupees(deposit)} deposit',
                        ),
                    ],
                  ),
                  if (items.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      items,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                  ],
                  if (instructions.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Note: $instructions',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                  if (orderLabel.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      orderLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                  if (_hasCallablePhone(phone) || address.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (_hasCallablePhone(phone))
                          TextButton.icon(
                            onPressed: () => _call(phone),
                            icon: const Icon(Icons.call_rounded, size: 18),
                            label: const Text('Call customer'),
                          ),
                        if (address.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => _navigate(
                              address: address,
                              lat: (s['lat'] as num?)?.toDouble(),
                              lng: (s['lng'] as num?)?.toDouble(),
                            ),
                            icon: const Icon(
                              Icons.navigation_outlined,
                              size: 18,
                            ),
                            label: const Text('Navigate'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            _riderAssignmentSection(
              s,
              c,
              riderName: riderName,
              stopDone: stopDone,
              stopFailed: stopFailed,
              isCancelled: isCancelled,
            ),
            const SizedBox(height: 18),
            if (isCancelled)
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.dangerTintOf(context),
                  border: Border.all(
                    color: ShodashaTheme.dangerInkOf(
                      context,
                    ).withValues(alpha: 0.3),
                  ),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cancel_outlined,
                      color: ShodashaTheme.dangerInkOf(context),
                      size: 26,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            vtr(
                              'ऑर्डर रद्द हो चुका है (Order Cancelled)',
                              'Order Cancelled',
                            ),
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.dangerInkOf(context),
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            vtr(
                              'यह ऑर्डर रद्द कर दिया गया है। कोई डिलीवरी या पेमेंट की आवश्यकता नहीं है।',
                              'This order has been cancelled. No delivery or payment required.',
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ShodashaTheme.inkSecondaryOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (stopDone)
              Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    color: ShodashaTheme.successInkOf(context),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      vtr('डिलीवरी पूरी हुई', 'Delivery completed'),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.successInkOf(context),
                      ),
                    ),
                  ),
                  if (phone.trim().isNotEmpty)
                    TextButton.icon(
                      onPressed: () => unawaited(
                        launchVendorDeliveryWhatsApp(
                          context,
                          customerName: name,
                          customerPhone: phone,
                          fullsDelivered: fullsExp,
                          emptiesReturned: emptiesExp,
                          cashCollectedPaise: cashCollectedPaise,
                          senderName: _vendorName.isNotEmpty
                              ? _vendorName
                              : (riderName.isNotEmpty ? riderName : 'Vendor'),
                          senderPhone: _vendorPhone,
                          senderRoleLabel: 'Vendor',
                          deliveredTimeLabel: formatVendorIstTime(
                            (s['synced_at'] ?? '').toString(),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.chat_rounded, size: 17),
                      label: const Text('WhatsApp'),
                    ),
                ],
              ),
            if (stopFailed)
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.dangerTintOf(context),
                  border: Border.all(
                    color: ShodashaTheme.dangerInkOf(
                      context,
                    ).withValues(alpha: 0.3),
                  ),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vtr(
                        'डिलीवरी असफल (घर बंद / मना किया)',
                        'Delivery Failed (Door Locked / Refused)',
                      ),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.dangerInkOf(context),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Reason: ${s['failure_reason'] ?? 'Not delivered'}',
                      style: TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.dangerInkOf(context),
                      ),
                    ),
                  ],
                ),
              ),
            if (!stopDone && !stopFailed && !isCancelled) ...[
              AppGradientButton(
                label: tripleDone
                    ? vtr('OTP दर्ज करें (PoD)', 'Enter Customer OTP')
                    : vtr(
                        'डिलीवरी हैंडओवर (जार + OTP)',
                        'Delivery Handover (Bottles + OTP)',
                      ),
                icon: Icons.verified_outlined,
                enabled: !c.submitting && !holdBlocked,
                onTap: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => HandoverSheet(
                    controller: c,
                    stopId: widget.stopId,
                    fullsExp: fullsExp,
                    emptiesExp: emptiesExp,
                    jarsHeld: widget.jarsHeld ?? held,
                    outbox: widget.outbox,
                    collectPaise: remainingPaise,
                    orderDuePaise: orderAmountDue ?? remainingPaise,
                    pastDuesPaise: pastDues,
                    paymentMode: paymentMode,
                    isSubscription: isSubscription,
                    isAdvancePaid: isAdvancePaid,
                    isOfflineCustomer: s['is_offline_customer'] == true,
                    otpRequired: s['otp_required'] is bool
                        ? s['otp_required'] as bool
                        : null,
                    tripleAlreadyDone: tripleDone,
                    onCompleted: widget.onCompleted,
                    onDeliveredDetail: (fullsGiven, emptiesCount, cashPaise) {
                      if (phone.trim().isEmpty || !mounted) return;
                      unawaited(
                        launchVendorDeliveryWhatsApp(
                          context,
                          customerName: name,
                          customerPhone: phone,
                          fullsDelivered: fullsGiven,
                          emptiesReturned: emptiesCount,
                          cashCollectedPaise: cashPaise,
                          senderName: _vendorName.isNotEmpty
                              ? _vendorName
                              : (riderName.isNotEmpty ? riderName : 'Vendor'),
                          senderPhone: _vendorPhone,
                          senderRoleLabel: 'Vendor',
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (tripleDone)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Bottles recorded — enter customer OTP to complete delivery.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                  ),
                ),
            ],
            if (!stopDone && !stopFailed && !isCancelled && isLinkSent)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'UPI link sent — do not collect cash; verify payment status.',
                  style: TextStyle(
                    color: ShodashaTheme.mutedOf(context),
                    fontSize: 13,
                  ),
                ),
              ),
            if (!stopDone && !stopFailed && !isCancelled) ...[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  if (!isSubscription &&
                      !isAdvancePaid &&
                      paymentMode != 'upi' &&
                      !isLinkSent &&
                      cashDue > 0) ...[
                    Expanded(
                      child: AppButton(
                        label: 'Collect cash (${rupees(cashDue)})',
                        kind: AppButtonKind.money,
                        icon: Icons.payments_outlined,
                        onPressed: c.submitting
                            ? null
                            : () => _postCash(c, cashDue),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Expanded(
                    child: AppButton(
                      label: 'More actions',
                      kind: AppButtonKind.primary,
                      icon: Icons.tune_rounded,
                      onPressed: c.submitting
                          ? null
                          : () => _openMoreActionsSheet(context, c),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StopStatPill extends StatelessWidget {
  const _StopStatPill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: ShodashaTheme.successInkOf(context)),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
