// Today route sheet: emerald liquid-glass summary + compact extra-request
// trigger + sequenced stop cards + SKIP list.

import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show ApiClient;
import '../../core/cascade.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import '../customers/customers_controller.dart';
import '../customers/customers_screen.dart';
import '../earnings/earnings_controller.dart';
import '../tracking/assign_rider_sheet.dart';
import '../tracking/fleet_map_sheet.dart';
import '../tracking/tracking_controller.dart';
import 'guest_sale_sheet.dart';
import 'route_controller.dart';
import 'widgets/vendor_route_timeline.dart';
import 'widgets/vendor_whatsapp_receipts_sheet.dart';

part 'placed_sheet.dart';
part 'widgets/route_widgets.dart';

class RouteScreen extends StatefulWidget {
  const RouteScreen({
    super.key,
    required this.controller,
    required this.onOpenStop,
    this.onOpenCustomers,
    this.onOpenSync,
    this.earnings,
    this.customers,
    this.api,
    this.tracking,
  });

  final RouteController controller;
  final void Function(RouteStop stop) onOpenStop;
  final VoidCallback? onOpenCustomers;
  final VoidCallback? onOpenSync;
  final EarningsController? earnings;
  final CustomersController? customers;
  final ApiClient? api;
  final VendorTrackingController? tracking;

  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

enum _RouteTab { pending, delivered, skipped }

class _RouteScreenState extends State<RouteScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  _RouteTab _tab = _RouteTab.pending;
  String _vendorName = '';
  String _vendorPhone = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load();
    unawaited(_loadVendorProfile());
  }

  Future<void> _loadVendorProfile() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final me = await api.me();
      if (!mounted) return;
      setState(() {
        _vendorName = (me['name'] ?? '').toString().trim();
        _vendorPhone = (me['phone'] ?? '').toString().trim();
      });
    } catch (_) {
      // Non-fatal.
    }
  }

  void _onChange() {
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _scrollCtrl.dispose();
    super.dispose();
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

  Future<void> _pullPlaced(RouteController c) async {
    final n = await c.refreshPlaced();
    if (!mounted) return;
    if (n == 0) {
      showAppToast(
        context,
        vtr('कोई नया ऑर्डर नहीं है', 'No new placed orders right now'),
      );
      return;
    }
    await showAppSheet<void>(
      context: context,
      builder: (_) => _PlacedSheet(controller: c),
    );
  }

  Future<void> _openExtraRequests(RouteController c) async {
    await showAppSheet<void>(
      context: context,
      builder: (_) => _ExtraRequestsSheet(controller: c),
    );
  }

  Future<void> _openAddCustomer() async {
    final cu = widget.customers;
    if (cu == null) return;
    final added = await showAddCustomerSheet(context, cu);
    if (added == true && mounted) {
      widget.controller.load(silent: true);
    }
  }

  Future<void> _openGuestSale() async {
    final api = widget.api;
    if (api == null) return;
    final saved = await showGuestSaleSheet(context, api: api);
    if (saved == true && mounted) {
      widget.controller.load(silent: true);
      widget.earnings?.load();
      widget.customers?.load();
    }
  }

  Future<void> _openBulkAssign(List<RouteStop> unassigned) async {
    final api = widget.api;
    if (api == null || unassigned.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final ids = unassigned.map((s) => s.id).toList(growable: false);
    final ok = await showAssignRiderSheet(
      context: context,
      api: api,
      stopId: '',
      tracking: widget.tracking,
      title: 'Assign ${ids.length} stops',
      subtitle: 'Pick a rider for all unassigned pending stops today.',
      onAssign: (riderId) async {
        try {
          await api.bulkAssignRiderToStops(stopIds: ids, riderId: riderId);
          return true;
        } catch (e) {
          if (mounted) {
            showAppToast(
              context,
              friendlyErrorText(e, fallback: 'Could not assign stops'),
              tone: AppToastTone.error,
            );
          }
          return false;
        }
      },
    );
    if (ok && mounted) {
      await widget.controller.load(silent: true);
      if (mounted) {
        showAppToast(
          context,
          'Assigned ${ids.length} stop${ids.length == 1 ? '' : 's'}',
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
          const AmbientWaterCanvas(height: 320),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: vtr('आज का रूट', "Today's route"),
                  trailing: (widget.customers != null || widget.api != null)
                      ? BubbleIconGroup(
                          actions: [
                            if (widget.api != null)
                              BubbleIconAction(
                                icon: Icons.point_of_sale_outlined,
                                tooltip: 'Add guest sale',
                                onPressed: _openGuestSale,
                              ),
                            if (widget.customers != null)
                              BubbleIconAction(
                                icon: Icons.person_add_alt_1_outlined,
                                tooltip: vtr('ग्राहक जोड़ें', 'Add customer'),
                                onPressed: _openAddCustomer,
                              ),
                            BubbleIconAction(
                              icon: Icons.refresh_rounded,
                              tooltip: vtr('रिफ्रेश करें', 'Refresh'),
                              onPressed: () => c.load(),
                            ),
                          ],
                        )
                      : EmeraldBubbleIconButton(
                          icon: Icons.refresh_rounded,
                          tooltip: vtr('रिफ्रेश करें', 'Refresh'),
                          onPressed: () => c.load(),
                        ),
                ),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(RouteController c) {
    switch (c.state) {
      case RouteState.loading:
        return ListView(
          padding: const EdgeInsets.fromLTRB(
            AppGrid.page,
            4,
            AppGrid.page,
            116,
          ),
          children: const [
            ShimmerSkeleton(height: 148, radius: 22),
            SizedBox(height: 16),
            ShimmerSkeleton(height: 84),
            SizedBox(height: 12),
            ShimmerSkeleton(height: 84),
            SizedBox(height: 12),
            ShimmerSkeleton(height: 84),
          ],
        );
      case RouteState.empty:
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppGrid.page,
              24,
              AppGrid.page,
              116,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LiquidGlassIcon(
                    icon: Icons.local_shipping_outlined,
                    size: 64,
                    iconSize: 30,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    vtr('ऑर्डर की प्रतीक्षा है', 'Waiting for orders'),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: ShodashaTheme.inkOf(context),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    vtr(
                      'नए ऑर्डर आते ही यहां दिखाई देंगे।',
                      'New orders assigned to you will appear here automatically.',
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  AppGradientButton(
                    label: c.placed.isNotEmpty
                        ? vtr(
                            'नए ऑर्डर (${c.placed.length}) स्वीकार करें',
                            'Accept ${c.placed.length} new orders',
                          )
                        : vtr('नए ऑर्डर देखें', 'Check new orders'),
                    icon: Icons.inbox_rounded,
                    onTap: () => _pullPlaced(c),
                  ),
                ],
              ),
            ),
          ),
        );
      case RouteState.offline:
      case RouteState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppGrid.page,
              24,
              AppGrid.page,
              116,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LiquidGlassIcon(
                  icon: c.state == RouteState.offline
                      ? Icons.cloud_off_rounded
                      : Icons.error_outline_rounded,
                  size: 60,
                  iconSize: 28,
                  color: ShodashaTheme.mutedOf(context),
                ),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: AppMotion.easeOut,
                  alignment: Alignment.topCenter,
                  child: c.pendingWhatsappReceipts.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: _whatsappReceiptsBanner(c),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.error ?? vtr('रूट लोड नहीं हुआ', 'Could not load route'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    color: ShodashaTheme.inkSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: vtr('फिर से कोशिश करें', 'Try again'),
                  busyLabel: vtr('लोड हो रहा है…', 'Retrying…'),
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: null,
                  onPressedAsync: () => c.load(),
                ),
              ],
            ),
          ),
        );
      case RouteState.loaded:
        break;
    }

    final pendingStops =
        c.stops.where((s) => !s.isDone && !s.isFailed && !s.isCancelled).toList();
    final unassignedPending = pendingStops
        .where((s) => s.riderName.trim().isEmpty)
        .toList(growable: false);
    final deliveredStops = c.stops.where((s) => s.isDone).toList();
    final skippedAll = [
      ...c.stops.where((s) => s.isFailed || s.isCancelled),
      ...c.skipped,
    ];
    final activeStops = switch (_tab) {
      _RouteTab.pending => pendingStops,
      _RouteTab.delivered => deliveredStops,
      _RouteTab.skipped => skippedAll,
    };

    return RefreshIndicator(
      color: ShodashaTheme.emerald,
      onRefresh: () => c.load(silent: true),
      child: PrimaryScrollController(
        controller: _scrollCtrl,
        child: Scrollbar(
          controller: _scrollCtrl,
          child: CascadeScope(
            itemCount: activeStops.length,
            child: ListView(
              controller: _scrollCtrl,
              padding: EdgeInsets.fromLTRB(
                AppGrid.page,
                4,
                AppGrid.page,
                BottomPadding.of(context, minimum: 116),
              ),
              children: [
                if (c.staleError != null && c.staleError!.isNotEmpty) ...[
                  _OfflineStaleBanner(
                    offline: c.staleOffline,
                    message: c.staleError!,
                    onRetry: () => c.load(),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                _todaySummaryCard(c),
                if (widget.tracking != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _liveFleetStrip(widget.tracking!),
                ],
                const SizedBox(height: AppSpacing.sm),
                _newOrdersStrip(c),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: AppMotion.easeOut,
                  alignment: Alignment.topCenter,
                  child: c.extraRequests.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: _extraRequestsBanner(c),
                        )
                      : const SizedBox.shrink(),
                ),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: AppMotion.easeOut,
                  alignment: Alignment.topCenter,
                  child: c.pendingWhatsappReceipts.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: _whatsappReceiptsBanner(c),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: AppSpacing.md),
                _RouteFilterTabs(
                  selected: _tab,
                  pendingCount: pendingStops.length,
                  deliveredCount: deliveredStops.length,
                  skippedCount: skippedAll.length,
                  onSelect: (t) {
                    HapticFeedback.selectionClick();
                    setState(() => _tab = t);
                  },
                ),
                if (_tab == _RouteTab.pending &&
                    widget.api != null &&
                    unassignedPending.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label:
                        'Assign ${unassignedPending.length} unassigned stop${unassignedPending.length == 1 ? '' : 's'}',
                    kind: AppButtonKind.secondary,
                    onPressed: () => _openBulkAssign(unassignedPending),
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                if (activeStops.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text(
                        switch (_tab) {
                          _RouteTab.pending => vtr(
                            'आज की सभी डिलीवरी पूरी हो गईं',
                            'All pending stops completed for today',
                          ),
                          _RouteTab.delivered => 'No completed deliveries yet today',
                          _RouteTab.skipped => 'No skipped or cancelled stops today',
                        },
                        style: TextStyle(
                          color: ShodashaTheme.mutedOf(context),
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < activeStops.length; i++)
                    CascadeItem(
                      index: i,
                      child: _stopCard(
                        activeStops[i],
                        isFirst: i == 0,
                        isLast: i == activeStops.length - 1,
                        greyed: _tab == _RouteTab.skipped,
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _liveFleetStrip(VendorTrackingController tracking) {
    return ListenableBuilder(
      listenable: tracking,
      builder: (context, _) {
        final riders = tracking.riders;
        final liveCount = tracking.liveCount;
        final staleCount = tracking.staleCount;
        final isStreaming = tracking.state == VendorStreamState.live;
        final statusText = riders.isEmpty
            ? vtr('कोई राइडर ड्यूटी पर नहीं', 'No riders on duty yet')
            : '$liveCount live${staleCount > 0 ? ' · $staleCount stale' : ''} · ${riders.length} on duty';

        return LayeredGlassSurface(
          padding: EdgeInsets.zero,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => VendorFleetMapScreen(
                    controller: tracking,
                    routeStops: widget.controller.stops,
                  ),
                ),
              ),
              borderRadius: BorderRadius.circular(AppGrid.rCard),
              child: Padding(
                padding: const EdgeInsets.all(AppGrid.x2),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: ShodashaTheme.successTintOf(context),
                      child: Icon(
                        isStreaming
                            ? Icons.wifi_tethering_rounded
                            : Icons.map_outlined,
                        size: 18,
                        color: ShodashaTheme.successInkOf(context),
                      ),
                    ),
                    const SizedBox(width: AppGrid.x2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            vtr('लाइव राइडर ट्रैकिंग', 'Live Rider Fleet'),
                            style: ShodashaType.bodyBoldOf(context),
                          ),
                          const SizedBox(height: AppGrid.iconGap),
                          Text(
                            statusText,
                            style: ShodashaType.microOf(context).copyWith(
                              color: ShodashaTheme.mutedOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      vtr('मैप देखें', 'Open map'),
                      style: ShodashaType.microOf(context).copyWith(
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.successInkOf(context),
                      ),
                    ),
                    const SizedBox(width: AppGrid.iconGap),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _todaySummaryCard(RouteController c) {
    final s = summarizeToday(c.stops);
    final deliveredJars = c.stops
        .where((st) => st.isDone && st.returnId.isEmpty)
        .fold<int>(0, (sum, st) => sum + st.fullsExpected);
    final newContainerJars = c.stops
        .where((st) => st.isDone && st.returnId.isEmpty)
        .fold<int>(0, (sum, st) {
      for (final item in st.items) {
        final sku = (item['sku'] ?? '').toString().toLowerCase();
        if (sku.contains('new') || sku.contains('container')) {
          return sum + ((item['qty'] as num?)?.toInt() ?? 0);
        }
      }
      return sum;
    });

    final deliveredText = newContainerJars > 0
        ? '$deliveredJars jars delivered today ($newContainerJars with container) · ${s.jars} total'
        : '$deliveredJars of ${s.jars} jars delivered today · ${s.users} customers';

    final progress = s.total > 0 ? (s.done / s.total).clamp(0.0, 1.0) : 0.0;

    final remainingStops = (s.total - s.done).clamp(0, s.total);
    return LayeredGlassSurface(
      borderRadius: AppGrid.rCard,
      blurSigma: 16,
      fillAlpha: 0.78,
      accentGlow: true,
      padding: const EdgeInsets.all(AppGrid.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  vtr('आज का हिसाब', "Today's summary"),
                  style: ShodashaType.titleOf(context),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppGrid.x1,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${s.done}/${s.total} stops',
                  style: ShodashaType.micro.copyWith(
                    color: ShodashaTheme.blueAccentOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppGrid.x1),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$remainingStops',
                style: ShodashaType.heroOf(context),
              ),
              const SizedBox(width: AppGrid.x1),
              Expanded(
                child: Text(
                  remainingStops == 1 ? 'stop left' : 'stops left',
                  style: ShodashaType.titleOf(context).copyWith(
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppGrid.x1),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: ShodashaTheme.isDark(context)
                  ? ShodashaTheme.borderDark
                  : Colors.white.withValues(alpha: 0.7),
              valueColor: AlwaysStoppedAnimation<Color>(
                ShodashaTheme.blueAccentOf(context),
              ),
            ),
          ),
          const SizedBox(height: AppGrid.x1),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            switchInCurve: AppMotion.easeOut,
            switchOutCurve: AppMotion.easeOut,
            child: Align(
              key: ValueKey(deliveredText),
              alignment: Alignment.centerLeft,
              child: Text(
                deliveredText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ShodashaType.bodyBoldOf(context).copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppGrid.iconGap),
          Text(
            'Collect ${rupees(s.collect)} (COD ${rupees(s.codCollect)} · UPI ${rupees(s.upiCollect)})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ShodashaType.micro.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
              color: ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
          const SizedBox(height: AppGrid.x1),
          _dashboardCta(c),
        ],
      ),
    );
  }

  Widget _dashboardCta(RouteController c) {
    if (c.pendingSync > 0 && widget.onOpenSync != null) {
      return AppGradientButton(
        label: 'Sync pending (${c.pendingSync})',
        icon: Icons.sync_rounded,
        onTap: widget.onOpenSync,
      );
    }
    final pending = c.stops
        .where((s) => !s.isDone && !s.isFailed && !s.isCancelled)
        .toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    if (pending.isNotEmpty) {
      final first = pending.first;
      return AppGradientButton(
        label: vtr(
          'डिलीवरी: ${first.customerName}',
          'Deliver: ${first.customerName}',
        ),
        icon: Icons.arrow_forward_rounded,
        onTap: () => widget.onOpenStop(first),
      );
    }
    return Row(
      children: [
        const Icon(
          Icons.check_circle_rounded,
          size: 18,
          color: ShodashaTheme.success,
        ),
        const SizedBox(width: 6),
        Text(
          vtr('सभी स्टॉप पूरे हो गए', 'All stops completed'),
          style: const TextStyle(
            color: ShodashaTheme.success,
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ],
    );
  }

  Widget _newOrdersStrip(RouteController c) {
    final hasNew = c.placed.isNotEmpty;
    return LayeredGlassSurface(
      borderRadius: AppGrid.rInner,
      accentGlow: hasNew,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _pullPlaced(c),
          borderRadius: BorderRadius.circular(AppGrid.rInner),
          child: Padding(
            padding: const EdgeInsets.all(AppGrid.x2),
            child: Row(
              children: [
                Icon(
                  Icons.inbox_outlined,
                  size: 20,
                  color: hasNew
                      ? ShodashaTheme.successInkOf(context)
                      : ShodashaTheme.mutedOf(context),
                ),
                const SizedBox(width: AppGrid.x1),
                Expanded(
                  child: Text(
                    hasNew
                        ? vtr(
                            'नए ऑर्डर (${c.placed.length}) — स्वीकार करें',
                            'New orders (${c.placed.length}) — tap to accept',
                          )
                        : vtr('नए ऑर्डर देखें', 'Check new orders'),
                    style: ShodashaType.bodyBoldOf(context).copyWith(
                      color: hasNew
                          ? ShodashaTheme.successInkOf(context)
                          : ShodashaTheme.inkOf(context),
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _extraRequestsBanner(RouteController c) {
    final count = c.extraRequests.length;
    final successInk = ShodashaTheme.successInkOf(context);
    return LayeredGlassSurface(
      borderRadius: AppGrid.rInner,
      accentGlow: true,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openExtraRequests(c),
          borderRadius: BorderRadius.circular(AppGrid.rInner),
          child: Padding(
            padding: const EdgeInsets.all(AppGrid.x2),
            child: Row(
              children: [
                Icon(
                  Icons.water_drop_outlined,
                  size: 20,
                  color: successInk,
                ),
                const SizedBox(width: AppGrid.x1),
                Expanded(
                  child: Text(
                    count == 1
                        ? '1 extra jar request pending'
                        : '$count extra jar requests pending',
                    style: ShodashaType.bodyBoldOf(context).copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: successInk,
                    ),
                  ),
                ),
                Text(
                  'Review',
                  style: ShodashaType.microOf(context).copyWith(
                    fontWeight: FontWeight.w700,
                    color: successInk,
                  ),
                ),
                const SizedBox(width: AppGrid.iconGap),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: successInk,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _whatsappReceiptsBanner(RouteController c) {
    final pending = c.pendingWhatsappReceipts;
    final count = pending.length;
    final successInk = ShodashaTheme.successInkOf(context);
    return LayeredGlassSurface(
      borderRadius: AppGrid.rInner,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => showVendorWhatsappReceiptsSheet(
            context,
            controller: c,
            vendorName: _vendorName,
            vendorPhone: _vendorPhone,
          ),
          borderRadius: BorderRadius.circular(AppGrid.rInner),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppGrid.x2,
              AppGrid.x1,
              AppGrid.x1,
              AppGrid.x1,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 19,
                  color: successInk,
                ),
                const SizedBox(width: AppGrid.x1),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        count == 1
                            ? '1 WhatsApp receipt ready'
                            : '$count WhatsApp receipts ready',
                        style: ShodashaType.bodyBoldOf(context).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      Text(
                        'Optional · Send from your number',
                        style: ShodashaType.microOf(context),
                      ),
                    ],
                  ),
                ),
                Text(
                  'Send',
                  style: ShodashaType.microOf(context).copyWith(
                    fontWeight: FontWeight.w700,
                    color: successInk,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    unawaited(
                      c.markWhatsappReceipts(
                        pending.map((s) => s.id).toList(growable: false),
                        'dismissed',
                      ),
                    );
                  },
                  tooltip: 'Ignore all receipts',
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
        ),
      ),
    );
  }

  Widget _stopCard(
    RouteStop s, {
    bool isFirst = false,
    bool isLast = false,
    bool greyed = false,
  }) {
    final collectDue = s.remainingPaise;
    final orderDue = s.orderAmountDuePaise ?? collectDue;
    final pastDues = s.pastDuesPaise ?? 0;

    String moneyLine;
    if (s.isDone && s.unpaidToday) {
      moneyLine = '${s.fullsExpected} jars · Unpaid today (Udhaar)';
    } else if (s.isDone && s.cashCollectedPaise > 0) {
      moneyLine = s.riderName.isNotEmpty
          ? 'Rider (${s.riderName}) collected ${rupees(s.cashCollectedPaise)}'
          : 'Cash collected ${rupees(s.cashCollectedPaise)}';
    } else if (s.isPaid) {
      moneyLine = '${s.paymentMode.toUpperCase()} · Paid';
    } else if (s.isLinkSent) {
      moneyLine = '${s.paymentMode.toUpperCase()} · UPI link sent';
    } else if (s.isAdvancePaid) {
      moneyLine = '${s.fullsExpected} jars · Advance paid (₹0 cash)';
    } else if (s.isSubscription) {
      moneyLine = '${s.fullsExpected} jars · Monthly plan (₹0 cash)';
    } else if (collectDue > 0) {
      if (pastDues > 0 && orderDue > 0) {
        moneyLine =
            '${s.fullsExpected} jars · Collect ${rupees(collectDue)} (${rupees(orderDue)} + ${rupees(pastDues)} dues)';
      } else if (pastDues > 0) {
        moneyLine = '${s.fullsExpected} jars · Collect ${rupees(collectDue)} dues';
      } else if (s.isPartial) {
        moneyLine =
            '${s.paymentMode.toUpperCase()} · Collect ${rupees(collectDue)}';
      } else {
        moneyLine =
            '${s.fullsExpected} jars · ${s.paymentMode.toUpperCase()} ${rupees(collectDue)}';
      }
    } else {
      moneyLine = '${s.fullsExpected} jars · ₹0 due';
    }

    final deliveredIst = formatVendorIstTime(s.syncedAt);
    final windowIst = formatVendorIstTime(s.windowStart);
    final timeLabel = s.isDone
        ? (deliveredIst.isNotEmpty
            ? 'Delivered $deliveredIst${s.riderName.isNotEmpty ? ' · ${s.riderName}' : ''}'
            : 'Delivered${s.riderName.isNotEmpty ? ' · ${s.riderName}' : ''}')
        : (windowIst.isNotEmpty ? windowIst : 'Stop #${s.seq}');

    return VendorRouteTimelineRow(
      stop: s,
      timeLabel: timeLabel,
      moneyLine: moneyLine,
      isFirst: isFirst,
      isLast: isLast,
      isNextActive: isFirst && !s.isDone && !s.isCancelled && !s.isFailed,
      greyed: greyed,
      onTapStop: () {
        if (widget.api != null) {
          unawaited(
            showVendorCustomerHistorySheet(
              context,
              api: widget.api!,
              stop: s,
              onOpenStopDetail: () => widget.onOpenStop(s),
              onPinUpdated: () => widget.controller.load(silent: true),
            ),
          );
        } else {
          widget.onOpenStop(s);
        }
      },
      onNavigate: s.address.isNotEmpty
          ? () => _navigate(address: s.address, lat: s.lat, lng: s.lng)
          : null,
      onWhatsApp: (s.isDone && s.customerPhone.trim().isNotEmpty && widget.api != null)
          ? () => unawaited(
                launchVendorDeliveryWhatsApp(
                  context,
                  customerName: s.customerName,
                  customerPhone: s.customerPhone,
                  fullsDelivered: s.fullsExpected,
                  emptiesReturned: s.emptiesExpected,
                  cashCollectedPaise: s.cashCollectedPaise,
                  senderName: s.riderName.isNotEmpty
                      ? s.riderName
                      : (_vendorName.isNotEmpty ? _vendorName : 'Vendor'),
                  senderPhone: _vendorPhone,
                  senderRoleLabel: s.riderName.isNotEmpty ? 'Rider / Vendor' : 'Vendor',
                  deliveredTimeLabel: deliveredIst,
                ),
              )
          : null,
    );
  }
}

class _RouteFilterTabs extends StatelessWidget {
  const _RouteFilterTabs({
    required this.selected,
    required this.pendingCount,
    required this.deliveredCount,
    required this.skippedCount,
    required this.onSelect,
  });

  final _RouteTab selected;
  final int pendingCount;
  final int deliveredCount;
  final int skippedCount;
  final ValueChanged<_RouteTab> onSelect;

  @override
  Widget build(BuildContext context) {
    Widget tab(_RouteTab value, String label, int count) {
      final active = selected == value;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onSelect(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: AppMotion.easeOut,
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: active ? ShodashaTheme.emeraldDark : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$label ($count)',
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: active
                    ? Colors.white
                    : ShodashaTheme.inkSecondaryOf(context),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Row(
        children: [
          tab(_RouteTab.pending, 'Pending', pendingCount),
          tab(_RouteTab.delivered, 'Delivered', deliveredCount),
          tab(_RouteTab.skipped, 'Skipped', skippedCount),
        ],
      ),
    );
  }
}

class _OfflineStaleBanner extends StatelessWidget {
  const _OfflineStaleBanner({
    required this.offline,
    required this.message,
    required this.onRetry,
  });

  final bool offline;
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final bg = offline
        ? (isDark ? const Color(0xFF2D220A) : ShodashaTheme.solarTint)
        : ShodashaTheme.blueTintOf(context);
    final fg = offline
        ? (isDark ? const Color(0xFFFDE68A) : ShodashaTheme.warning)
        : ShodashaTheme.blueAccentOf(context);
    final border = offline
        ? (isDark ? const Color(0x66FACC15) : ShodashaTheme.solarBorder)
        : fg.withValues(alpha: 0.30);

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
          borderRadius: BorderRadius.circular(AppGrid.rCard),
          border: Border.all(color: border),
        ),
        child: Row(
          children: [
            Icon(
              offline ? Icons.cloud_off_rounded : Icons.history_rounded,
              size: 20,
              color: fg,
            ),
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

