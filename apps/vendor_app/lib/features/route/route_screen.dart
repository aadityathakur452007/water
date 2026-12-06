// Today route sheet: emerald liquid-glass summary + compact extra-request
// trigger + sequenced stop cards + SKIP list.

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show ApiClient;
import '../../core/cascade.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../core/vendor_locale.dart';
import '../../shared/ui/app_button.dart';
import '../../shared/ui/app_gradient_button.dart';
import '../../shared/ui/app_sheet.dart';
import '../../shared/ui/app_toast.dart';
import '../../shared/ui/section_header.dart';
import '../../shared/ui/vendor_liquid_glass.dart';
import '../customers/customers_controller.dart';
import '../customers/customers_screen.dart';
import '../earnings/earnings_controller.dart';
import 'route_controller.dart';

part 'placed_sheet.dart';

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
  });

  final RouteController controller;
  final void Function(RouteStop stop) onOpenStop;
  final VoidCallback? onOpenCustomers;
  final VoidCallback? onOpenSync;
  final EarningsController? earnings;
  final CustomersController? customers;
  final ApiClient? api;

  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load();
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
      showAppToast(
        context,
        vtr('ग्राहक जुड़ गया', 'Customer added'),
        tone: AppToastTone.success,
      );
      widget.controller.load(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: vtr('आज का रूट', "Today's route"),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.customers != null) ...[
                        EmeraldBubbleIconButton(
                          icon: Icons.person_add_alt_1_outlined,
                          tooltip: vtr('ग्राहक जोड़ें', 'Add customer'),
                          onPressed: _openAddCustomer,
                        ),
                        const SizedBox(width: 4),
                      ],
                      EmeraldBubbleIconButton(
                        icon: Icons.refresh_rounded,
                        tooltip: vtr('रिफ्रेश करें', 'Refresh'),
                        onPressed: () => c.load(),
                      ),
                    ],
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
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 116),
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
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 116),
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
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: ShodashaTheme.ink,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    vtr(
                      'नए ऑर्डर आते ही यहां दिखाई देंगे।',
                      'New orders assigned to you will appear here automatically.',
                    ),
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: ShodashaTheme.muted,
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
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 116),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LiquidGlassIcon(
                  icon: c.state == RouteState.offline
                      ? Icons.cloud_off_rounded
                      : Icons.error_outline_rounded,
                  size: 60,
                  iconSize: 28,
                  color: ShodashaTheme.muted,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.error ?? vtr('रूट लोड नहीं हुआ', 'Could not load route'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: ShodashaTheme.inkSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: vtr('फिर से कोशिश करें', 'Try again'),
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: () => c.load(),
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
    final deliveredStops =
        c.stops.where((s) => s.isDone || s.isFailed || s.isCancelled).toList();

    return RefreshIndicator(
      color: ShodashaTheme.emerald,
      onRefresh: () => c.load(silent: true),
      child: PrimaryScrollController(
        controller: _scrollCtrl,
        child: Scrollbar(
          controller: _scrollCtrl,
          child: CascadeScope(
            itemCount: c.stops.length + c.skipped.length,
            child: ListView(
              controller: _scrollCtrl,
              padding: EdgeInsets.fromLTRB(
                24,
                4,
                24,
                BottomPadding.of(context, minimum: 116),
              ),
              children: [
                _todaySummaryCard(c),
                const SizedBox(height: AppSpacing.md),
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
                SectionHeader(
                  title: vtr('बाकी डिलीवरी', 'Pending'),
                  trailing: Text(
                    '${pendingStops.length}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ),
                if (pendingStops.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      vtr(
                        'आज की सभी डिलीवरी पूरी हो गईं',
                        'All pending stops completed for today',
                      ),
                      style: const TextStyle(
                        color: ShodashaTheme.muted,
                        fontSize: 13.5,
                      ),
                    ),
                  )
                else
                  for (var i = 0; i < pendingStops.length; i++) ...[
                    CascadeItem(index: i, child: _stopCard(pendingStops[i])),
                    if (i < pendingStops.length - 1)
                      const SizedBox(height: AppSpacing.sm),
                  ],
                if (deliveredStops.isNotEmpty) ...[
                  SectionHeader(
                    title: vtr('पूरी हुई डिलीवरी', 'Delivered'),
                    trailing: Text(
                      '${deliveredStops.length}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ),
                  for (var i = 0; i < deliveredStops.length; i++) ...[
                    CascadeItem(
                      index: pendingStops.length + i,
                      child: _stopCard(deliveredStops[i]),
                    ),
                    if (i < deliveredStops.length - 1)
                      const SizedBox(height: AppSpacing.sm),
                  ],
                ],
                if (c.skipped.isNotEmpty) ...[
                  SectionHeader(
                    title: vtr('रोकी गई (SKIP)', 'Skipped'),
                    trailing: Text(
                      '${c.skipped.length}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ),
                  for (var i = 0; i < c.skipped.length; i++) ...[
                    CascadeItem(
                      index: c.stops.length + i,
                      child: _stopCard(c.skipped[i], greyed: true),
                    ),
                    if (i < c.skipped.length - 1)
                      const SizedBox(height: AppSpacing.sm),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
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

    return LiquidGlassCard(
      tinted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                vtr('आज का हिसाब', "Today's summary"),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  letterSpacing: -0.2,
                  color: ShodashaTheme.ink,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: ShodashaTheme.emerald.withValues(alpha: 0.2),
                  ),
                ),
                child: Text(
                  '${s.done}/${s.total} stops',
                  style: const TextStyle(
                    color: ShodashaTheme.emeraldDark,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ShodashaTheme.inkSecondary,
                  fontSize: 13.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Collect ${rupees(s.collect)} (COD ${rupees(s.codCollect)} · UPI ${rupees(s.upiCollect)})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              fontFeatures: [FontFeature.tabularFigures()],
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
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
    return Material(
      color: ShodashaTheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: hasNew
              ? ShodashaTheme.emerald.withValues(alpha: 0.4)
              : ShodashaTheme.border,
        ),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _pullPlaced(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.inbox_outlined,
                size: 20,
                color: hasNew ? ShodashaTheme.emerald : ShodashaTheme.muted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hasNew
                      ? vtr(
                          'नए ऑर्डर (${c.placed.length}) — स्वीकार करें',
                          'New orders (${c.placed.length}) — tap to accept',
                        )
                      : vtr('नए ऑर्डर देखें', 'Check new orders'),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: hasNew ? ShodashaTheme.emeraldDark : ShodashaTheme.ink,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: ShodashaTheme.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _extraRequestsBanner(RouteController c) {
    final count = c.extraRequests.length;
    return Material(
      color: ShodashaTheme.emeraldTint,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: ShodashaTheme.emerald.withValues(alpha: 0.3),
        ),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openExtraRequests(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              const Icon(
                Icons.water_drop_outlined,
                size: 20,
                color: ShodashaTheme.emeraldDark,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  count == 1
                      ? '1 extra jar request pending'
                      : '$count extra jar requests pending',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: ShodashaTheme.emeraldDeep,
                  ),
                ),
              ),
              const Text(
                'Review',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: ShodashaTheme.emeraldDark,
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: ShodashaTheme.emeraldDark,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stopCard(RouteStop s, {bool greyed = false}) {
    final failed = s.isFailed;
    final cancelled = s.isCancelled;
    final amount = s.totalPaise > 0 ? s.totalPaise : s.cashDuePaise;

    String moneyLine;
    if (s.returnId.isNotEmpty) {
      moneyLine = 'Empty jar pickup · ${s.emptiesExpected} jars';
    } else if (s.isDone && s.cashCollectedPaise > 0) {
      moneyLine = s.riderName.isNotEmpty
          ? 'Rider (${s.riderName}) collected ${rupees(s.cashCollectedPaise)}'
          : 'Rider collected ${rupees(s.cashCollectedPaise)}';
    } else if (s.isPaid) {
      moneyLine = '${s.paymentMode.toUpperCase()} · Paid';
    } else if (s.isLinkSent) {
      moneyLine = '${s.paymentMode.toUpperCase()} · UPI link sent';
    } else if (s.isPartial) {
      moneyLine =
          '${s.paymentMode.toUpperCase()} · Collect ${rupees(s.remainingPaise)}';
    } else if (amount > 0) {
      moneyLine =
          '${s.fullsExpected} jars · ${s.paymentMode.toUpperCase()} ${rupees(amount)}';
    } else {
      moneyLine = '${s.fullsExpected} jars · Monthly plan (₹0 cash)';
    }

    return Opacity(
      opacity: greyed || failed || cancelled ? 0.65 : 1.0,
      child: _PressableStopCard(
        enabled: !greyed,
        onTap: () => widget.onOpenStop(s),
        color: cancelled ? ShodashaTheme.dangerTint : ShodashaTheme.surface,
        borderColor: cancelled
            ? ShodashaTheme.danger.withValues(alpha: 0.35)
            : ShodashaTheme.border,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: cancelled
                      ? ShodashaTheme.danger
                      : s.isDone
                          ? ShodashaTheme.success
                          : ShodashaTheme.emerald,
                  foregroundColor: Colors.white,
                  child: cancelled
                      ? const Icon(Icons.close, size: 18)
                      : s.isDone
                          ? const Icon(Icons.check_rounded, size: 18)
                          : Text(
                              '${s.seq}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.customerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        cancelled
                            ? vtr('ऑर्डर रद्द', 'Order cancelled by customer')
                            : failed
                                ? vtr('डिलीवरी असफल', 'Delivery failed')
                                : moneyLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: (cancelled || failed)
                              ? ShodashaTheme.danger
                              : (s.isDone
                                  ? ShodashaTheme.success
                                  : ShodashaTheme.emeraldDark),
                        ),
                      ),
                      if (s.address.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          s.address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (s.address.isNotEmpty)
                  IconButton(
                    icon: const Icon(
                      Icons.navigation_outlined,
                      color: ShodashaTheme.emeraldDark,
                      size: 20,
                    ),
                    tooltip: 'Navigate',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => _navigate(
                      address: s.address,
                      lat: s.lat,
                      lng: s.lng,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
  }
}

class _PressableStopCard extends StatefulWidget {
  const _PressableStopCard({
    required this.enabled,
    required this.onTap,
    required this.color,
    required this.borderColor,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onTap;
  final Color color;
  final Color borderColor;
  final Widget child;

  @override
  State<_PressableStopCard> createState() => _PressableStopCardState();
}

class _PressableStopCardState extends State<_PressableStopCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled
          ? (_) => setState(() => _pressed = true)
          : null,
      onPointerUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      onPointerCancel: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      child: AnimatedScale(
        scale: _pressed && widget.enabled && !reduceMotion ? 0.985 : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 100 : 180),
        curve: AppMotion.easeOut,
        child: Material(
          color: widget.color,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: widget.borderColor),
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          ),
          child: InkWell(
            onTap: widget.enabled
                ? () {
                    HapticFeedback.selectionClick();
                    widget.onTap();
                  }
                : null,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _ExtraRequestsSheet extends StatefulWidget {
  const _ExtraRequestsSheet({required this.controller});

  final RouteController controller;

  @override
  State<_ExtraRequestsSheet> createState() => _ExtraRequestsSheetState();
}

class _ExtraRequestsSheetState extends State<_ExtraRequestsSheet> {
  String? _busyId;

  Future<void> _decide(String id, bool approve) async {
    if (_busyId != null) return;
    setState(() => _busyId = id);
    final ok = await widget.controller.decideExtraRequest(id, approve);
    if (!mounted) return;
    setState(() => _busyId = null);
    showAppToast(
      context,
      ok
          ? (approve
              ? 'Extra jars approved for today'
              : 'Extra jar request declined')
          : 'Could not update request',
      tone: ok ? AppToastTone.success : AppToastTone.error,
    );
    if (ok && widget.controller.extraRequests.isEmpty) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final requests = widget.controller.extraRequests;
        return AppSheet(
          title: 'Extra jar requests (${requests.length})',
          onClose: () => Navigator.of(context).pop(),
          child: requests.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No pending extra jar requests.',
                    style: TextStyle(color: ShodashaTheme.muted),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final req in requests) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.bg,
                          borderRadius:
                              BorderRadius.circular(ShodashaTheme.radius),
                          border: Border.all(color: ShodashaTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${req['customer_name'] ?? 'Customer'} · +${req['requested_qty'] ?? 1} jars',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: ShodashaTheme.ink,
                              ),
                            ),
                            if ((req['note'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                req['note'].toString(),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: ShodashaTheme.muted,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: AppButton(
                                    label: 'Decline',
                                    kind: AppButtonKind.secondary,
                                    height: 48,
                                    onPressed: _busyId != null
                                        ? null
                                        : () => _decide(
                                              (req['id'] ?? '').toString(),
                                              false,
                                            ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: AppButton(
                                    label: 'Approve',
                                    kind: AppButtonKind.primary,
                                    height: 48,
                                    busy:
                                        _busyId == (req['id'] ?? '').toString(),
                                    onPressed: _busyId != null
                                        ? null
                                        : () => _decide(
                                              (req['id'] ?? '').toString(),
                                              true,
                                            ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}
