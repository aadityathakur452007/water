import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../route_map/route_map_screen.dart';
import '../sync/rider_sync_controller.dart';
import '../tracking/permission_primer_sheet.dart';
import '../tracking/tracking_service.dart';
import 'widgets/pod_sheet.dart';

part 'widgets/delivery_badges.dart';

enum RouteLoadState { loading, error, empty, ready }

enum _DeliveryFilter { pending, completed }

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({
    super.key,
    required this.api,
    required this.loadState,
    required this.stops,
    required this.summary,
    required this.dutyStatus,
    required this.errorMessage,
    required this.onRefresh,
    this.tracking,
    this.syncController,
    this.onOpenShift,
  });

  final ApiClient api;
  final RouteLoadState loadState;
  final List<Map<String, dynamic>> stops;
  final Map<String, dynamic> summary;
  final String dutyStatus;
  final String? errorMessage;
  final Future<void> Function({bool silent}) onRefresh;
  final RiderTrackingController? tracking;
  final RiderSyncController? syncController;
  final VoidCallback? onOpenShift;

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  _DeliveryFilter _filter = _DeliveryFilter.pending;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matchesQuery(Map<String, dynamic> stop, String q) {
    if (q.isEmpty) return true;
    final needle = q.toLowerCase();
    final name = (stop['customer_name']?.toString() ?? '').toLowerCase();
    final phone = (stop['customer_phone']?.toString() ?? '').toLowerCase();
    final addr = (stop['address'] as Map<String, dynamic>?) ?? const {};
    final formatted = (addr['formatted']?.toString() ?? '').toLowerCase();
    final landmark = (addr['landmark']?.toString() ?? '').toLowerCase();
    final seq = (stop['seq']?.toString() ?? '').toLowerCase();
    return name.contains(needle) ||
        phone.contains(needle) ||
        formatted.contains(needle) ||
        landmark.contains(needle) ||
        seq == needle ||
        '#$seq'.contains(needle);
  }

  Future<void> _makeCall(String phone) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return;
    final dialTarget = digits.length == 10 ? '+91$digits' : '+$digits';
    final uri = Uri.parse('tel:$dialTarget');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _openRouteMap(Map<String, dynamic> stop) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RouteMapScreen(
          api: widget.api,
          stops: widget.stops,
          tracking: widget.tracking,
          focusStopId: stop['id']?.toString(),
          onMarkDelivered: _openPodSheet,
          onCall: _makeCall,
        ),
      ),
    );
    // Server may have silently re-sequenced stops (auto-optimize): refresh
    // so this list matches the order the rider just saw on the map.
    await widget.onRefresh(silent: true);
  }

  /// Returns the sheet outcome so callers (route map) only advance their
  /// local stop list on a real delivery/fail/cancel — never on dismiss.
  Future<String> _openPodSheet(Map<String, dynamic> stop) async {
    if (widget.dutyStatus != 'on_duty') {
      if (widget.onOpenShift != null) {
        widget.onOpenShift!();
      } else {
        showAppToast(
          context,
          'You are off duty. Switch on duty in Shift to deliver stops.',
          tone: AppToastTone.info,
        );
      }
      return 'dismissed';
    }
    final outcome = Completer<String>();
    void complete(String value) {
      if (!outcome.isCompleted) outcome.complete(value);
    }

    await showAppSheet<void>(
      context: context,
      builder: (_) => PodSheet(
        stop: stop,
        api: widget.api,
        syncController: widget.syncController,
        onSuccessDetail: (cashPaise, emptiesCollected) {
          showAppToast(
            context,
            cashPaise > 0
                ? 'Delivered · ₹${cashPaise ~/ 100} cash · $emptiesCollected empties'
                : 'Delivered · $emptiesCollected empties',
            tone: AppToastTone.success,
          );
        },
        onSuccess: () {
          complete('delivered');
          widget.onRefresh(silent: false);
        },
        onFailed: () {
          complete('failed');
          showAppToast(context, 'Stop marked failed', tone: AppToastTone.info);
          widget.onRefresh(silent: false);
        },
        onQueuedOffline: () {
          complete('delivered');
          showAppToast(
            context,
            'Saved offline — will sync automatically when signal returns',
            tone: AppToastTone.info,
          );
        },
        onCancelled: () {
          complete('cancelled');
          showAppToast(context, 'Stop cancelled', tone: AppToastTone.info);
          widget.onRefresh(silent: false);
        },
      ),
    );
    complete('dismissed');
    return outcome.future;
  }

  @override
  Widget build(BuildContext context) {
    final riderName = widget.api.riderUser?['name']?.toString() ?? 'Rider';
    final total = widget.summary['total'] as int? ?? 0;
    final delivered = widget.summary['delivered'] as int? ?? 0;
    final pending = widget.summary['pending'] as int? ?? 0;
    final closedCount = widget.stops
        .where((s) => s['status'] != 'pending')
        .length;
    final isOnDuty = widget.dutyStatus == 'on_duty';

    final visibleStops = widget.stops.where((s) {
      final matchesTab = _filter == _DeliveryFilter.pending
          ? s['status'] == 'pending'
          : s['status'] != 'pending';
      return matchesTab && _matchesQuery(s, _searchQuery);
    }).toList();

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const AmbientWaterCanvas(height: 320),
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RiderPageHeader(
                      title: "Today's route",
                      subtitle:
                          '$riderName · ${isOnDuty ? 'On duty' : 'Off duty'}',
                      trailing: SkyBubbleIconButton(
                        icon: Icons.refresh_rounded,
                        tooltip: 'Refresh route',
                        onPressed: widget.loadState == RouteLoadState.loading
                            ? null
                            : () => widget.onRefresh(silent: false),
                      ),
                    ),
                    if (widget.tracking != null)
                      TrackingStatusPill(
                        tracking: widget.tracking!,
                        onTap: widget.onOpenShift,
                      ),
                    if (widget.syncController != null)
                      _SyncOutboxBanner(
                        syncController: widget.syncController!,
                        onSynced: () => widget.onRefresh(silent: false),
                      ),
                    Expanded(
                      child: _buildBody(
                        total: total,
                        delivered: delivered,
                        pending: pending,
                        closedCount: closedCount,
                        visibleStops: visibleStops,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody({
    required int total,
    required int delivered,
    required int pending,
    required int closedCount,
    required List<Map<String, dynamic>> visibleStops,
  }) {
    if (widget.loadState == RouteLoadState.loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(AppGrid.page, 0, AppGrid.page, 116),
        children: const [
          ShimmerSkeleton(height: 92, borderRadius: ShodashaTheme.radius),
          SizedBox(height: AppSpacing.lg),
          ShimmerSkeleton(height: 44, borderRadius: 999),
          SizedBox(height: AppSpacing.lg),
          ShimmerSkeleton(height: 180, borderRadius: ShodashaTheme.radius),
          SizedBox(height: AppSpacing.md),
          ShimmerSkeleton(height: 180, borderRadius: ShodashaTheme.radius),
        ],
      );
    }

    if (widget.loadState == RouteLoadState.error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: LiquidGlassCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LiquidGlassIcon(
                  icon: Icons.error_outline_rounded,
                  color: ShodashaTheme.danger,
                  size: 48,
                  iconSize: 24,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  widget.errorMessage ?? 'Could not load today’s route',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14.5,
                    color: ShodashaTheme.inkSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppGradientButton(
                  label: 'Retry',
                  busyLabel: 'Retrying…',
                  icon: Icons.refresh_rounded,
                  onTap: null,
                  onTapAsync: () => widget.onRefresh(silent: false),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scrollbar(
      child: RefreshIndicator(
        color: ShodashaTheme.blue,
        onRefresh: () => widget.onRefresh(silent: false),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppGrid.page,
            0,
            AppGrid.page,
            64 + MediaQuery.viewPaddingOf(context).bottom + 24,
          ),
          children: [
            if (widget.errorMessage != null &&
                widget.errorMessage!.isNotEmpty) ...[
              _RiderOfflineBanner(
                message: widget.errorMessage!,
                onRetry: () => widget.onRefresh(silent: false),
              ),
              const SizedBox(height: AppGrid.x1),
            ],
            // Hero Metric First + Glass Progress Pill (stays compact above fold)
            HeroMetricBlock(
              eyebrow: 'Active Deliveries',
              value: '$pending',
              unit: pending == 1 ? 'stop left' : 'stops left',
              trailing: LayeredGlassSurface(
                borderRadius: AppGrid.rInner,
                blurSigma: 14,
                fillAlpha: 0.78,
                accentGlow: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppGrid.x2,
                  vertical: AppGrid.x1,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$delivered/$total delivered',
                      style: ShodashaType.micro.copyWith(
                        color: ShodashaTheme.blueAccentOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: AppGrid.iconGap),
                    SizedBox(
                      width: 88,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: total > 0 ? (delivered / total) : 0,
                          minHeight: 6,
                          backgroundColor: ShodashaTheme.isDark(context)
                              ? ShodashaTheme.borderDark
                              : Colors.white.withValues(alpha: 0.8),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            ShodashaTheme.blueAccentOf(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppGrid.x1),

            // Segmented Pill Filter
            Row(
              children: [
                Expanded(
                  child: _FilterTab(
                    label: 'Pending ($pending)',
                    active: _filter == _DeliveryFilter.pending,
                    onTap: () =>
                        setState(() => _filter = _DeliveryFilter.pending),
                  ),
                ),
                const SizedBox(width: AppGrid.x1),
                Expanded(
                  child: _FilterTab(
                    label: 'Completed ($closedCount)',
                    active: _filter == _DeliveryFilter.completed,
                    onTap: () =>
                        setState(() => _filter = _DeliveryFilter.completed),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppGrid.x1),

            // Stop Search Bar
            if (widget.stops.isNotEmpty) ...[
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search name, phone, address, #seq',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: ShodashaTheme.surfaceOf(context),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    borderSide: BorderSide(
                      color: ShodashaTheme.borderOf(context),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    borderSide: BorderSide(
                      color: ShodashaTheme.borderOf(context),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppGrid.x1),
            ] else
              const SizedBox(height: AppGrid.iconGap),

            if (visibleStops.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xl),
                child: LiquidGlassCard(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LiquidGlassIcon(
                        icon: widget.stops.isEmpty
                            ? Icons.local_shipping_outlined
                            : _searchQuery.isNotEmpty
                            ? Icons.search_off_rounded
                            : _filter == _DeliveryFilter.pending
                            ? Icons.check_circle_outline_rounded
                            : Icons.inbox_outlined,
                        size: 48,
                        iconSize: 24,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        widget.stops.isEmpty
                            ? 'No stops assigned yet'
                            : _searchQuery.isNotEmpty
                            ? 'No stops match "$_searchQuery"'
                            : _filter == _DeliveryFilter.pending
                            ? 'All deliveries completed for today'
                            : 'No completed deliveries yet',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      if (widget.stops.isEmpty) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Pull down to refresh once your vendor assigns stops to your route.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: ShodashaTheme.mutedOf(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              for (var i = 0; i < visibleStops.length; i++) ...[
                _buildStopCard(visibleStops[i], i),
                if (i < visibleStops.length - 1)
                  const SizedBox(height: AppSpacing.md),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildStopCard(Map<String, dynamic> stop, int index) {
    final isDelivered = stop['status'] == 'done';
    final isCancelled =
        stop['status'] == 'cancelled' || stop['order_state'] == 'cancelled';
    final isFailed = stop['status'] == 'failed';
    final customerName = stop['customer_name']?.toString() ?? 'Customer';
    final phone = stop['customer_phone']?.toString() ?? '';
    final qty = stop['quantity']?.toString() ?? '1';
    final address = (stop['address'] as Map<String, dynamic>?) ?? {};
    final formatted = address['formatted']?.toString() ?? 'Delivery address';
    final landmark = address['landmark']?.toString() ?? '';
    final amountDue = stop['amount_due'] as int? ?? 0;
    final isOffline = stop['is_offline_customer'] == true;

    return LiquidGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Name + Compact Navigate / Call bubble icons
          Row(
            children: [
              Expanded(
                child: Text(
                  customerName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ShodashaType.bodyBoldOf(context).copyWith(
                    color: isDelivered
                        ? ShodashaTheme.mutedOf(context)
                        : ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              if (!isDelivered && !isCancelled && !isFailed)
                SkyBubbleIconButton(
                  icon: Icons.navigation_rounded,
                  tooltip: 'Navigate',
                  size: 40,
                  iconSize: 18,
                  onPressed: () => _openRouteMap(stop),
                ),
              if (!isDelivered && !isCancelled && !isFailed && phone.isNotEmpty)
                const SizedBox(width: 8),
              if (phone.isNotEmpty)
                SkyBubbleIconButton(
                  icon: Icons.call_rounded,
                  tooltip: 'Call customer',
                  size: 40,
                  iconSize: 18,
                  onPressed: () => _makeCall(phone),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),

          // Address + Landmark
          Text(
            formatted,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: ShodashaType.micro.copyWith(
              height: 1.35,
              color: isDelivered
                  ? ShodashaTheme.mutedOf(context)
                  : ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
          if (landmark.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Landmark: $landmark',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ShodashaType.micro.copyWith(
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
          ],
          const SizedBox(height: AppGrid.x1),

          // High-signal badges only: Qty + Payment (+ No OTP only when offline)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _Badge(
                label: '$qty × 20L Jar',
                bg: ShodashaTheme.blueTintOf(context),
                fg: ShodashaTheme.blueAccentOf(context),
                icon: Icons.water_drop_rounded,
              ),
              if (isOffline)
                _Badge(
                  label: 'No OTP',
                  bg: ShodashaTheme.bgOf(context),
                  fg: ShodashaTheme.mutedOf(context),
                  icon: Icons.verified_user_outlined,
                ),
              if (widget.syncController?.hasPendingStop(
                    stop['id']?.toString() ?? '',
                  ) ??
                  false)
                _Badge(
                  label: 'Queued offline',
                  bg: ShodashaTheme.warningTintOf(context),
                  fg: ShodashaTheme.warningInkOf(context),
                  icon: Icons.cloud_upload_outlined,
                ),
              switch (resolveHandoverMode(stop)) {
                HandoverMode.dailySubscription => _Badge(
                  label: stop['is_advance_paid'] == true
                      ? 'Advance Paid · ₹0'
                      : 'Monthly Plan · ₹0',
                  bg: ShodashaTheme.blueTintOf(context),
                  fg: ShodashaTheme.blueAccentOf(context),
                  icon: Icons.calendar_month_rounded,
                ),
                HandoverMode.monthEndDues => () {
                  final orderDue =
                      (stop['order_amount_due'] as num?)?.toInt() ?? 0;
                  final pastDues =
                      (stop['past_dues'] as num?)?.toInt() ?? amountDue;
                  final lbl = orderDue > 0 && pastDues > 0
                      ? 'Collect ₹${(amountDue / 100).toStringAsFixed(0)} (₹${(orderDue / 100).toStringAsFixed(0)} + ₹${(pastDues / 100).toStringAsFixed(0)} dues)'
                      : 'Collect Dues: ₹${(amountDue / 100).toStringAsFixed(0)}';
                  return _Badge(
                    label: lbl,
                    bg: ShodashaTheme.warningTintOf(context),
                    fg: ShodashaTheme.warningInkOf(context),
                    icon: Icons.payments_rounded,
                  );
                }(),
                HandoverMode.standardCod => _Badge(
                  label:
                      'Collect ₹${(amountDue / 100).toStringAsFixed(0)} Cash',
                  bg: ShodashaTheme.warningTintOf(context),
                  fg: ShodashaTheme.warningInkOf(context),
                  icon: Icons.payments_rounded,
                ),
                HandoverMode.unpaidUdhaar => _Badge(
                  label: 'Unpaid today (Udhaar)',
                  bg: ShodashaTheme.warningTintOf(context),
                  fg: ShodashaTheme.warningInkOf(context),
                  icon: Icons.receipt_long_rounded,
                ),
                HandoverMode.paidCash => () {
                  final cashAmt =
                      (stop['cash_collected'] as num?)?.toInt() ??
                      (stop['order_amount'] as num?)?.toInt() ??
                      0;
                  return _Badge(
                    label: cashAmt > 0
                        ? 'Paid in Cash (₹${(cashAmt / 100).toStringAsFixed(0)})'
                        : 'Paid in Cash',
                    bg: ShodashaTheme.successTintOf(context),
                    fg: ShodashaTheme.successInkOf(context),
                    icon: Icons.payments_rounded,
                  );
                }(),
                HandoverMode.prepaid => _Badge(
                  label: 'Paid Online (₹0 Cash)',
                  bg: ShodashaTheme.successTintOf(context),
                  fg: ShodashaTheme.successInkOf(context),
                  icon: Icons.check_circle_outline_rounded,
                ),
              },
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          // Single Clear Primary Action / Status
          if (isDelivered)
            const Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: ShodashaTheme.successDark,
                  size: 18,
                ),
                SizedBox(width: 6),
                Text(
                  'Delivered successfully',
                  style: TextStyle(
                    color: ShodashaTheme.successDark,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ],
            )
          else if (isCancelled)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: ShodashaTheme.dangerTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                border: Border.all(
                  color: ShodashaTheme.dangerInkOf(context)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.block_rounded,
                    color: ShodashaTheme.dangerInkOf(context),
                    size: 18,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Order cancelled — do not deliver. Return jar to vehicle stock.',
                      style: TextStyle(
                        color: ShodashaTheme.dangerInkOf(context),
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (isFailed)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ShodashaTheme.dangerTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    color: ShodashaTheme.dangerInkOf(context),
                    size: 16,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      'Failed: ${stop['failure_reason'] ?? 'Not delivered'}',
                      style: TextStyle(
                        color: ShodashaTheme.dangerInkOf(context),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            AppGradientButton(
              label: isOffline ? 'Mark Delivered (No OTP)' : 'Mark Delivered',
              icon: isOffline ? Icons.verified_outlined : Icons.key_rounded,
              onTap: () => _openPodSheet(stop),
            ),
        ],
      ),
    );
  }
}

class _SyncOutboxBanner extends StatelessWidget {
  const _SyncOutboxBanner({
    required this.syncController,
    required this.onSynced,
  });

  final RiderSyncController syncController;
  final VoidCallback onSynced;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: syncController,
      builder: (context, _) {
        final pending = syncController.queue.length;
        final rejected = syncController.rejected;
        final result = syncController.result;
        if (pending == 0 && rejected.isEmpty && result == null) {
          return const SizedBox.shrink();
        }
        final hasError =
            rejected.isNotEmpty ||
            syncController.tone == RiderSyncTone.serverError ||
            syncController.tone == RiderSyncTone.networkError;
        final bg = hasError
            ? ShodashaTheme.dangerTintOf(context)
            : ShodashaTheme.warningTintOf(context);
        final fg = hasError
            ? ShodashaTheme.dangerInkOf(context)
            : ShodashaTheme.warningInkOf(context);

        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(color: fg.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      pending > 0
                          ? Icons.cloud_upload_outlined
                          : Icons.sync_problem_rounded,
                      size: 18,
                      color: fg,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pending > 0
                            ? '$pending delivery pending sync'
                            : (result ?? '${rejected.length} sync rejected'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (pending > 0)
                      TextButton(
                        onPressed: syncController.syncing
                            ? null
                            : () async {
                                final ok = await syncController.syncNow();
                                if (ok) onSynced();
                              },
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 40),
                          foregroundColor: fg,
                        ),
                        child: Text(
                          syncController.syncing ? 'Syncing…' : 'Sync now',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      )
                    else if (result != null && rejected.isEmpty)
                      IconButton(
                        tooltip: 'Dismiss',
                        onPressed: syncController.clearResult,
                        icon: Icon(Icons.close_rounded, size: 18, color: fg),
                      ),
                  ],
                ),
                for (final r in rejected) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${r['stop_id']}: ${r['message'] ?? r['code']}'
                          '${r['cash_warning'] != null ? ' • ${r['cash_warning']}' : ''}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: fg,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => syncController.discardRejected(
                          (r['stop_id'] ?? '').toString(),
                        ),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 36),
                          foregroundColor: fg,
                        ),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RiderOfflineBanner extends StatelessWidget {
  const _RiderOfflineBanner({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final bg = isDark ? const Color(0xFF2D220A) : ShodashaTheme.solarTint;
    final fg = isDark ? const Color(0xFFFDE68A) : ShodashaTheme.warning;
    final border = isDark ? const Color(0x66FACC15) : ShodashaTheme.solarBorder;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppGrid.x2,
          vertical: AppGrid.x1,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppGrid.rInner),
          border: Border.all(color: border),
        ),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: fg),
            const SizedBox(width: AppGrid.x1),
            Expanded(
              child: Text(
                message,
                style: ShodashaType.micro.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: AppGrid.x1),
            AppButton(
              label: 'Retry',
              busyLabel: 'Retrying…',
              kind: AppButtonKind.ghost,
              expand: false,
              height: 40,
              onPressed: null,
              onPressedAsync: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}
