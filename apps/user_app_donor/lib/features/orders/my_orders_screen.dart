// Donor orders screen, backed by cursor-paged OrdersController + /orders/stats.
// Features sky-water gradient top wash, glassmorphic lifetime delivered jars
// counter, compact progressive-disclosure order cards, and Scrollbar.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_state_view.dart';
import '../household/household.dart';
import 'bill_screen.dart';
import 'order_card.dart';
import 'orders_controller.dart';
import 'tracking_screen.dart';

enum _SummaryRange { days7, days30, allTime }

class DonorOrdersScreen extends StatefulWidget {
  const DonorOrdersScreen({
    super.key,
    required this.controller,
    this.household,
    this.isGuest = false,
    this.onSignIn,
    this.onSupport,
    this.onStartOrder,
  });

  final OrdersController controller;
  final HouseholdController? household;
  final bool isGuest;
  final VoidCallback? onSignIn;
  final VoidCallback? onSupport;
  final VoidCallback? onStartOrder;

  @override
  State<DonorOrdersScreen> createState() => _DonorOrdersScreenState();
}

class _DonorOrdersScreenState extends State<DonorOrdersScreen> {
  final Set<String> _expandedMonths = {};
  final Set<String> _expandedOrderIds = {};
  _SummaryRange _range = _SummaryRange.days30;
  bool _pushing = false;

  @override
  void initState() {
    super.initState();
    if (!widget.isGuest && widget.controller.status == OrdersListStatus.initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.isGuest) widget.controller.load();
      });
    }
  }

  Future<void> _push(Widget page) async {
    if (_pushing) return;
    _pushing = true;
    try {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      _pushing = false;
    }
  }

  Future<void> _track(Order order) async {
    if (_pushing) return;
    _pushing = true;
    try {
      final cancelled = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => TrackingScreen(
            controller: widget.controller,
            orderId: order.id,
            onSupport: widget.onSupport,
          ),
        ),
      );
      if (cancelled == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ordersStrings['cancelledBanner']!)),
        );
        widget.controller.load();
      }
    } finally {
      _pushing = false;
    }
  }

  void _bill(Order order) => _push(BillScreen(order: order));

  CustomerOrderSummary _resolveSummary(OrdersController c) {
    final s = c.summary ?? buildSummaryFromOrders(c.allOrders);
    final st = c.deliveryStats;
    if (st == null) return s;
    final allOrders = st.totalDeliveredOrders > s.allTime.orders
        ? st.totalDeliveredOrders
        : s.allTime.orders;
    final allJars = st.totalDeliveredJars > s.allTime.containers
        ? st.totalDeliveredJars
        : s.allTime.containers;
    return CustomerOrderSummary(
      days7: s.days7,
      days30: s.days30,
      allTime: OrderSummaryBucket(
        orders: allOrders,
        containers: allJars,
        spentPaise: s.allTime.spentPaise,
        cashPaise: s.allTime.cashPaise,
        upiPaise: s.allTime.upiPaise,
        duesPaise: s.allTime.duesPaise,
        cancelled: s.allTime.cancelled,
      ),
      dailySeries: s.dailySeries,
    );
  }

  String _monthKey(Order o) {
    final d =
        (o.windowStart.year > 2000
                ? o.windowStart
                : (o.createdAt ?? DateTime.now()))
            .toLocal();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
  }

  String _monthLabel(String key) {
    final parts = key.split('-');
    if (parts.length != 2) return key;
    final y = int.tryParse(parts[0]) ?? 2026;
    final m = (int.tryParse(parts[1]) ?? 1).clamp(1, 12);
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[m - 1]} $y';
  }

  List<_MonthGroup> _groupByMonth(List<Order> orders) {
    final map = <String, List<Order>>{};
    for (final o in orders) {
      map.putIfAbsent(_monthKey(o), () => []).add(o);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final k in keys)
        _MonthGroup(key: k, label: _monthLabel(k), orders: map[k]!),
    ];
  }

  @override
  Widget build(BuildContext context) {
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
                  title: 'My orders',
                  trailing: widget.isGuest
                      ? null
                      : WaterBubbleIconButton(
                          icon: Icons.refresh_rounded,
                          tooltip: 'Refresh orders',
                          onPressed: widget.controller.load,
                        ),
                ),
                Expanded(
                  child: widget.isGuest
                      ? ListView(
                          padding: EdgeInsets.fromLTRB(
                            AppGrid.page,
                            AppGrid.x1,
                            AppGrid.page,
                            MediaQuery.viewPaddingOf(context).bottom + 92,
                          ),
                          children: [
                            LayeredGlassSurface(
                              padding: const EdgeInsets.all(AppGrid.x2),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Icon(
                                    Icons.local_shipping_outlined,
                                    size: 36,
                                    color: ShodashaTheme.blueAccentOf(context),
                                  ),
                                  const SizedBox(height: AppGrid.x2),
                                  Text(
                                    'Track deliveries live',
                                    style: ShodashaType.titleOf(context),
                                  ),
                                  const SizedBox(height: AppGrid.x1),
                                  Text(
                                    'Once signed in, every order shows your delivery partner on the map, your 4-digit handover OTP, and itemized bills.',
                                    style: ShodashaType.bodyOf(context).copyWith(
                                      color: ShodashaTheme.inkSecondaryOf(context),
                                    ),
                                  ),
                                  const SizedBox(height: AppGrid.x3),
                                  if (widget.onStartOrder != null) ...[
                                    AppButton(
                                      label: 'Preview order pricing',
                                      kind: AppButtonKind.primary,
                                      onPressed: widget.onStartOrder,
                                    ),
                                    const SizedBox(height: AppGrid.x1),
                                  ],
                                  if (widget.onSignIn != null)
                                    AppButton(
                                      label: 'Sign in',
                                      kind: AppButtonKind.secondary,
                                      onPressed: widget.onSignIn,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, _) {
                      final c = widget.controller;
                      if (c.status == OrdersListStatus.loading &&
                          c.totalCount == 0) {
                        return ListView(
                          padding: const EdgeInsets.fromLTRB(
                            AppGrid.page,
                            0,
                            AppGrid.page,
                            AppGrid.x3,
                          ),
                          children: [
                            AppStateView.loading(
                              lines: 4,
                              message: 'Loading your orders',
                            ),
                          ],
                        );
                      }
                      if (c.status == OrdersListStatus.error &&
                          c.totalCount == 0) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppGrid.page,
                          ),
                          child: AppStateView.error(
                            isNetwork: c.isOffline,
                            title: c.isOffline ? null : 'Could not load orders',
                            message: c.errorMessage,
                            onRetry: c.load,
                          ),
                        );
                      }
                      final all = c.allOrders;
                      final active = all.where(_isActive).toList();
                      final closed = all.where((o) => !_isActive(o)).toList();
                      final summary = _resolveSummary(c);
                      final groups = _groupByMonth(closed);

                      return RefreshIndicator(
                        color: ShodashaTheme.blue,
                        onRefresh: c.refresh,
                        child: Scrollbar(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              AppGrid.page,
                              0,
                              AppGrid.page,
                              MediaQuery.viewPaddingOf(context).bottom + 92,
                            ),
                            children: [
                              if (widget.household?.state.canOrder ?? true) ...[
                                _OrderPosSummaryCard(
                                  summary: summary,
                                  range: _range,
                                  onRangeChanged: (r) =>
                                      setState(() => _range = r),
                                ),
                                const SizedBox(height: 16),
                              ] else ...[
                                CapabilityLockedBanner(
                                  title: 'Today\'s deliveries',
                                  message:
                                      householdStrings['ordersReceiverLocked']!,
                                  roleLabel:
                                      widget.household!.state.role.displayLabel,
                                ),
                                const SizedBox(height: 16),
                              ],
                              if (c.isOffline)
                                AppBanner.offline(
                                  message: 'New orders may not appear until you reconnect.',
                                  onRetry: c.refresh,
                                )
                              else if (c.errorMessage != null)
                                AppBanner.stale(
                                  message: c.isServerError
                                      ? 'Connection issue · Showing saved orders'
                                      : 'Could not refresh · Showing saved orders',
                                  onRetry: c.load,
                                ),
                              if (all.isEmpty) ...[
                                const SizedBox(height: AppSpacing.lg),
                                AppStateView.empty(
                                  icon: Icons.receipt_long_outlined,
                                  title:
                                      (widget.household?.state.canOrder ?? true)
                                      ? 'No orders yet'
                                      : 'No deliveries today',
                                  message:
                                      (widget.household?.state.canOrder ?? true)
                                      ? 'Your first 20L jar is a few taps away. Every '
                                            'delivery shows up here with live status.'
                                      : 'Today\'s doorstep delivery status and OTP will appear here.',
                                  actionLabel:
                                      (widget.household?.state.canOrder ?? true)
                                      ? (widget.onStartOrder == null
                                            ? null
                                            : 'Book water')
                                      : null,
                                  onAction: widget.onStartOrder,
                                ),
                              ] else ...[
                                if (active.isNotEmpty) ...[
                                  const SectionHeader(
                                    title: 'Active',
                                    padding: EdgeInsets.only(
                                      top: AppSpacing.xs,
                                      bottom: AppSpacing.sm,
                                    ),
                                  ),
                                  ...active.map(_card),
                                ],
                                if (groups.isNotEmpty) ...[
                                  const SectionHeader(title: 'Past orders'),
                                  for (var i = 0; i < groups.length; i++)
                                    _MonthAccordion(
                                      group: groups[i],
                                      expanded:
                                          (i == 0 &&
                                              !_expandedMonths.contains(
                                                'collapsed:${groups[i].key}',
                                              )) ||
                                          _expandedMonths.contains(
                                            groups[i].key,
                                          ),
                                      onToggle: () {
                                        HapticFeedback.selectionClick();
                                        setState(() {
                                          final k = groups[i].key;
                                          if (i == 0) {
                                            final ck = 'collapsed:$k';
                                            if (!_expandedMonths.remove(ck)) {
                                              _expandedMonths.add(ck);
                                            }
                                          } else {
                                            if (!_expandedMonths.remove(k)) {
                                              _expandedMonths.add(k);
                                            }
                                          }
                                        });
                                      },
                                      expandedOrderIds: _expandedOrderIds,
                                      onToggleOrder: (id) {
                                        HapticFeedback.selectionClick();
                                        setState(() {
                                          if (!_expandedOrderIds.remove(id)) {
                                            _expandedOrderIds.add(id);
                                          }
                                        });
                                      },
                                      onBill: _bill,
                                      onSupport: widget.onSupport,
                                    ),
                                ],
                              ],
                              if (c.hasMore) ...[
                                const SizedBox(height: AppSpacing.md),
                                AppButton(
                                  label: 'Load older orders',
                                  kind: AppButtonKind.secondary,
                                  busy: c.loadingMore,
                                  busyLabel: 'Loading…',
                                  onPressed: c.loadingMore ? null : c.loadMore,
                                ),
                              ],
                              if (c.loadMoreFailed) ...[
                                const SizedBox(height: AppSpacing.sm),
                                AppBanner.stale(
                                  message:
                                      c.loadMoreError ??
                                      'Could not load more orders.',
                                  onRetry: c.retryLoadMore,
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Order o) => DonorOrderCard(
    order: o,
    onTrack: () => _track(o),
    onBill: () => _bill(o),
    onSupport: widget.onSupport,
  );

  static bool _isActive(Order o) => !{
    OrderState.delivered,
    OrderState.cancelled,
    OrderState.rejected,
    OrderState.failed,
  }.contains(o.state);
}

class _MonthGroup {
  const _MonthGroup({
    required this.key,
    required this.label,
    required this.orders,
  });
  final String key;
  final String label;
  final List<Order> orders;
}

class _OrderPosSummaryCard extends StatelessWidget {
  const _OrderPosSummaryCard({
    required this.summary,
    required this.range,
    required this.onRangeChanged,
  });

  final CustomerOrderSummary summary;
  final _SummaryRange range;
  final ValueChanged<_SummaryRange> onRangeChanged;

  OrderSummaryBucket get _bucket => switch (range) {
    _SummaryRange.days7 => summary.days7,
    _SummaryRange.days30 => summary.days30,
    _SummaryRange.allTime => summary.allTime,
  };

  @override
  Widget build(BuildContext context) {
    final b = _bucket;
    return LiquidGlassCard(
      tinted: true,
      outerRadius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LiquidGlassIcon(
                icon: Icons.water_drop_rounded,
                size: 36,
                iconSize: 18,
                color: ShodashaTheme.blueAccentOf(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Water summary',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              _RangeSegmentedPill(range: range, onChanged: onRangeChanged),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Containers',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    DewFlow(
                      value: b.containers,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total spent',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    DewFlow(
                      value: b.spentPaise,
                      format: (v) => formatInr(v.toInt()),
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: ShodashaTheme.blueAccentOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _MiniStatChip(
                label:
                    '${b.orders} ${b.orders == 1 ? 'delivery' : 'deliveries'}',
              ),
              if (b.cashPaise > 0)
                _MiniStatChip(label: 'Cash ${formatInr(b.cashPaise)}'),
              if (b.upiPaise > 0)
                _MiniStatChip(label: 'UPI ${formatInr(b.upiPaise)}'),
              if (b.cancelled > 0)
                _MiniStatChip(label: '${b.cancelled} cancelled'),
            ],
          ),
        ],
      ),
    );
  }
}

class _RangeSegmentedPill extends StatelessWidget {
  const _RangeSegmentedPill({required this.range, required this.onChanged});

  final _SummaryRange range;
  final ValueChanged<_SummaryRange> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget chip(_SummaryRange value, String label) {
      final active = range == value;
      return GestureDetector(
        onTap: () {
          if (!active) {
            HapticFeedback.selectionClick();
            onChanged(value);
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
          constraints: const BoxConstraints(minWidth: 38, minHeight: 32),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active ? ShodashaTheme.blue : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : ShodashaTheme.mutedOf(context),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(_SummaryRange.days7, '7D'),
          chip(_SummaryRange.days30, '30D'),
          chip(_SummaryRange.allTime, 'All'),
        ],
      ),
    );
  }
}

class _MonthAccordion extends StatelessWidget {
  const _MonthAccordion({
    required this.group,
    required this.expanded,
    required this.onToggle,
    required this.expandedOrderIds,
    required this.onToggleOrder,
    required this.onBill,
    this.onSupport,
  });

  final _MonthGroup group;
  final bool expanded;
  final VoidCallback onToggle;
  final Set<String> expandedOrderIds;
  final ValueChanged<String> onToggleOrder;
  final ValueChanged<Order> onBill;
  final VoidCallback? onSupport;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    var jars = 0;
    var spent = 0;
    var delivered = 0;
    for (final o in group.orders) {
      if (o.state == OrderState.delivered) {
        delivered++;
        final q = o.containerQty + o.refillQty;
        jars += q > 0 ? q : 1;
        spent += o.totalPaise;
      }
    }

    final border = ShodashaTheme.borderOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: ShodashaTheme.surfaceOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.label,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$delivered ${delivered == 1 ? 'delivery' : 'deliveries'} · '
                            '$jars ${jars == 1 ? 'container' : 'containers'}',
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatInr(spent),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0.0,
                      duration: Duration(milliseconds: reduceMotion ? 0 : 180),
                      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: Duration(milliseconds: reduceMotion ? 0 : 200),
              curve: const Cubic(0.23, 1.0, 0.32, 1.0),
              alignment: Alignment.topCenter,
              child: expanded
                  ? Column(
                      children: [
                        Divider(height: 1, color: border),
                        for (var i = 0; i < group.orders.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              indent: 16,
                              endIndent: 16,
                              color: border,
                            ),
                          _CompactPastOrderRow(
                            order: group.orders[i],
                            expanded: expandedOrderIds.contains(
                              group.orders[i].id,
                            ),
                            onTap: () => onToggleOrder(group.orders[i].id),
                            onBill: () => onBill(group.orders[i]),
                            onSupport: onSupport,
                          ),
                        ],
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactPastOrderRow extends StatelessWidget {
  const _CompactPastOrderRow({
    required this.order,
    required this.expanded,
    required this.onTap,
    required this.onBill,
    this.onSupport,
  });

  final Order order;
  final bool expanded;
  final VoidCallback onTap;
  final VoidCallback onBill;
  final VoidCallback? onSupport;

  String get _title {
    final total = order.refillQty + order.containerQty;
    if (total > 0) return '$total × 20L Water Container';
    final s = order.itemSummary.trim();
    return s.isEmpty ? '20L Water Container' : s;
  }

  String get _shortDate {
    final d =
        (order.windowStart.year > 2000
                ? order.windowStart
                : (order.createdAt ?? DateTime.now()))
            .toLocal();
    return '${d.day} ${kShortMonths[d.month - 1]}';
  }

  Color _dotColor(BuildContext context) => switch (order.state) {
    OrderState.delivered => ShodashaTheme.successInkOf(context),
    OrderState.cancelled => ShodashaTheme.mutedOf(context),
    _ => ShodashaTheme.dangerInkOf(context),
  };

  @override
  Widget build(BuildContext context) {
    final isDelivered = order.state == OrderState.delivered;
    final ref = order.id.length > 8
        ? order.id.substring(0, 8).toUpperCase()
        : order.id;
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: _dotColor(context),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_shortDate · ${orderStateLabel(order.state)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatInr(order.totalPaise),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: isDelivered ? ink : muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            if (expanded) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '#$ref · ${order.paymentLabel}',
                      style: TextStyle(
                        fontSize: 12,
                        color: muted,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onBill,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(64, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(ordersStrings['viewBill']!),
                  ),
                  if (!isDelivered && onSupport != null)
                    TextButton(
                      onPressed: onSupport,
                      style: TextButton.styleFrom(
                        foregroundColor: ShodashaTheme.dangerInkOf(context),
                        minimumSize: const Size(64, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Help'),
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

class _MiniStatChip extends StatelessWidget {
  const _MiniStatChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
    );
  }
}
