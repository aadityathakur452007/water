import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../route_map/route_map_screen.dart';
import '../route_map/route_plan.dart' show stopLatLng;
import '../sync/rider_sync_controller.dart';
import '../tracking/permission_primer_sheet.dart';
import '../tracking/tracking_service.dart';
import 'widgets/customer_history_sheet.dart';
import 'widgets/pod_sheet.dart';
import 'widgets/route_timeline.dart';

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
          final phone = stop['customer_phone']?.toString() ?? '';
          if (phone.trim().isNotEmpty && mounted) {
            unawaited(
              _promptWhatsAppAfterDelivery(
                stop: stop,
                cashPaise: cashPaise,
                emptiesCollected: emptiesCollected,
              ),
            );
          }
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

  Future<void> _promptWhatsAppAfterDelivery({
    required Map<String, dynamic> stop,
    required int cashPaise,
    required int emptiesCollected,
  }) async {
    final custName = stop['customer_name']?.toString() ?? 'Customer';
    final nowIst = formatIstTimeLabel(DateTime.now().toUtc().toIso8601String());
    final send = await showAppDialog<bool>(
      context: context,
      title: 'Delivery marked successful',
      message:
          'Send a WhatsApp confirmation to $custName with your phone number?',
      actions: [
        const AppDialogAction<bool>(label: 'Later', value: false),
        const AppDialogAction<bool>(
          label: 'Send WhatsApp',
          value: true,
          isDefault: true,
        ),
      ],
    );
    if (send == true && mounted) {
      await launchRiderDeliveryWhatsApp(
        context,
        stop: stop,
        api: widget.api,
        cashPaise: cashPaise,
        emptiesReturned: emptiesCollected,
        deliveredTimeLabel: nowIst,
      );
    }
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
            // Reference Dark Route Summary Pill (modeled on reference UI)
            _RiderRouteSummaryPill(
              pending: pending,
              delivered: delivered,
              total: total,
              stops: widget.stops,
              onOpenMap: widget.stops.isEmpty
                  ? null
                  : () => _openRouteMap(
                        widget.stops.firstWhere(
                          (s) => s['status'] == 'pending',
                          orElse: () => widget.stops.first,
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
              for (var i = 0; i < visibleStops.length; i++)
                _buildStopCard(
                  visibleStops[i],
                  i,
                  isFirst: i == 0,
                  isLast: i == visibleStops.length - 1,
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildStopCard(
    Map<String, dynamic> stop,
    int index, {
    bool isFirst = false,
    bool isLast = false,
  }) {
    final isDelivered = stop['status'] == 'done';
    final isCancelled =
        stop['status'] == 'cancelled' || stop['order_state'] == 'cancelled';
    final isFailed = stop['status'] == 'failed';
    final isPending = !isDelivered && !isCancelled && !isFailed;
    final seq = (stop['seq'] as num?)?.toInt() ?? (index + 1);
    final customerName = stop['customer_name']?.toString() ?? 'Customer';
    final phone = stop['customer_phone']?.toString() ?? '';
    final qty = stop['quantity']?.toString() ?? '1';
    final address = (stop['address'] as Map<String, dynamic>?) ?? {};
    final formatted = address['formatted']?.toString() ?? 'Delivery address';
    final landmark = address['landmark']?.toString() ?? '';
    final amountDue = (stop['amount_due'] as num?)?.toInt() ?? 0;
    final otpRequired = stop['otp_required'] == null
        ? stop['is_offline_customer'] != true
        : stop['otp_required'] == true;
    final pinMissing = stopLatLng(stop) == null;
    final queuedOffline =
        widget.syncController?.hasPendingStop(stop['id']?.toString() ?? '') ??
        false;

    final deliveredIst = formatIstTimeLabel(stop['synced_at']?.toString());
    final windowIst = formatIstTimeLabel(stop['window_start']?.toString());
    final timeLabel = isDelivered
        ? (deliveredIst.isNotEmpty ? 'Delivered $deliveredIst' : 'Delivered')
        : (windowIst.isNotEmpty ? windowIst : 'Stop #$seq');

    final moneyNote = switch (resolveHandoverMode(stop)) {
      HandoverMode.dailySubscription =>
        stop['is_advance_paid'] == true ? 'Advance Paid' : 'Monthly Plan',
      HandoverMode.monthEndDues => 'Collect Dues ₹${amountDue ~/ 100}',
      HandoverMode.standardCod => 'Collect ₹${amountDue ~/ 100} Cash',
      HandoverMode.unpaidUdhaar => 'Udhaar',
      HandoverMode.paidCash => 'Paid Cash',
      HandoverMode.prepaid => 'Paid Online',
    };
    final metaLine = isCancelled
        ? 'Cancelled · tap to view history'
        : isFailed
        ? 'Failed: ${stop['failure_reason'] ?? 'Not delivered'}'
        : '$qty × 20L Jar';

    return RouteTimelineStopRow(
      seq: seq,
      customerName: customerName,
      address: formatted,
      landmark: landmark,
      timeLabel: timeLabel,
      metaLine: metaLine,
      moneyLabel: (!isCancelled && !isFailed) ? moneyNote : '',
      noOtpBadge: !otpRequired && isPending,
      isFirst: isFirst,
      isLast: isLast,
      isNextActive: isFirst && isPending,
      isDone: isDelivered,
      isCancelled: isCancelled,
      isFailed: isFailed,
      pinMissing: isPending && pinMissing,
      queuedOffline: queuedOffline,
      onTapStop: () => unawaited(
        showRiderCustomerHistorySheet(
          context,
          api: widget.api,
          stop: stop,
          onDeliver: _openPodSheet,
          onNavigate: _openRouteMap,
          onCall: _makeCall,
          onPinUpdated: () => unawaited(widget.onRefresh(silent: true)),
        ),
      ),
      onDeliver: isPending ? () => _openPodSheet(stop) : null,
      onNavigate: isPending ? () => _openRouteMap(stop) : null,
      onCall: phone.isNotEmpty ? () => _makeCall(phone) : null,
      onWhatsApp: (isDelivered && phone.isNotEmpty)
          ? () => unawaited(
                launchRiderDeliveryWhatsApp(
                  context,
                  stop: stop,
                  api: widget.api,
                  deliveredTimeLabel: deliveredIst,
                ),
              )
          : null,
    );
  }
}

class _RiderRouteSummaryPill extends StatelessWidget {
  const _RiderRouteSummaryPill({
    required this.pending,
    required this.delivered,
    required this.total,
    required this.stops,
    this.onOpenMap,
  });

  final int pending;
  final int delivered;
  final int total;
  final List<Map<String, dynamic>> stops;
  final VoidCallback? onOpenMap;

  @override
  Widget build(BuildContext context) {
    final pendingJars = stops
        .where((s) => s['status'] == 'pending')
        .fold<int>(0, (sum, s) => sum + ((s['quantity'] as num?)?.toInt() ?? 1));
    final nextStop = stops.where((s) => s['status'] == 'pending').firstOrNull;
    final nextName = nextStop?['customer_name']?.toString() ?? 'All done';
    final estMins = pending * 8;
    final finishDt = DateTime.now().add(Duration(minutes: estMins));
    final finishLabel =
        '${finishDt.hour.toString().padLeft(2, '0')}:${finishDt.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF14171D),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x28000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Text(
            '$pending',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
              height: 1.0,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pending > 0 ? 'stops left · Next: $nextName' : 'All stops completed',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$pendingJars jars remaining · $delivered/$total done',
                  style: const TextStyle(
                    color: Color(0xFF9CA3AF),
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                pending > 0 ? finishLabel : 'Done',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (onOpenMap != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onOpenMap,
                  child: const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Text(
                      'Live Map ›',
                      style: TextStyle(
                        color: Color(0xFFF97316),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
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
