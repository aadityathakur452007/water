// Donor orders screen, backed by cursor-paged OrdersController + /orders/stats.
// Features sky-water gradient top wash, glassmorphic lifetime delivered jars
// counter, compact progressive-disclosure order cards, and Scrollbar.

import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_button.dart';
import '../../shared/ui/app_state_view.dart';
import '../../shared/ui/section_header.dart';
import 'bill_screen.dart';
import 'order_card.dart';
import 'orders_controller.dart';
import 'tracking_screen.dart';

class DonorOrdersScreen extends StatefulWidget {
  const DonorOrdersScreen({
    super.key,
    required this.controller,
    this.onSupport,
    this.onStartOrder,
  });

  final OrdersController controller;
  final VoidCallback? onSupport;
  final VoidCallback? onStartOrder;

  @override
  State<DonorOrdersScreen> createState() => _DonorOrdersScreenState();
}

class _DonorOrdersScreenState extends State<DonorOrdersScreen> {
  bool _pushing = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller.status == OrdersListStatus.initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.load();
      });
    }
  }

  Future<void> _push(Widget page) async {
    if (_pushing) return;
    _pushing = true;
    try {
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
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

  OrderDeliveryStats _resolveStats(OrdersController c) {
    if (c.deliveryStats != null) return c.deliveryStats!;
    var ordersCount = 0;
    var refills = 0;
    var newJars = 0;
    for (final o in c.allOrders) {
      if (o.state == OrderState.delivered) {
        ordersCount++;
        refills += o.refillQty;
        newJars += o.containerQty;
      }
    }
    return OrderDeliveryStats(
      totalDeliveredOrders: ordersCount,
      totalRefillJars: refills,
      totalNewJars: newJars,
      totalDeliveredJars: refills + newJars,
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 290 + topPad,
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF93C5FD),
                    Color(0xFFBAE6FD),
                    Color(0xFFE0F2FE),
                    Color(0xFFF8FAFC),
                  ],
                  stops: [0.0, 0.32, 0.70, 1.0],
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final c = widget.controller;
              if (c.status == OrdersListStatus.loading && c.totalCount == 0) {
                return ListView(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    topPad + 16,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  children: [
                    _HeaderBar(onRefresh: c.load),
                    const SizedBox(height: 16),
                    AppStateView.loading(
                      lines: 4,
                      message: 'Loading your orders',
                    ),
                  ],
                );
              }
              if (c.status == OrdersListStatus.error && c.totalCount == 0) {
                return AppStateView.error(
                  isNetwork: c.isOffline,
                  title: c.isOffline ? null : 'Could not load orders',
                  message: c.errorMessage,
                  onRetry: c.load,
                );
              }
              final all = c.allOrders;
              final active = all.where(_isActive).toList();
              final closed = all.where((o) => !_isActive(o)).toList();
              final stats = _resolveStats(c);

              return RefreshIndicator(
                color: ShodashaTheme.blue,
                onRefresh: c.refresh,
                child: Scrollbar(
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      topPad + 10,
                      AppSpacing.lg,
                      MediaQuery.viewPaddingOf(context).bottom + 92,
                    ),
                    children: [
                      _HeaderBar(onRefresh: c.load),
                      const SizedBox(height: 12),
                      _DeliveredSummaryCard(stats: stats),
                      const SizedBox(height: 14),
                      if (c.isOffline)
                        AppBanner.offline(
                          message:
                              'New orders may not appear until you reconnect.',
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
                          title: 'No orders yet',
                          message:
                              'Your first 20L jar is a few taps away. Every '
                              'delivery shows up here with live status.',
                          actionLabel: widget.onStartOrder == null
                              ? null
                              : 'Book water',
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
                        if (closed.isNotEmpty) ...[
                          const SectionHeader(title: 'Past orders'),
                          ...closed.map(_card),
                        ],
                      ],
                      if (c.hasMore) ...[
                        const SizedBox(height: AppSpacing.md),
                        AppButton(
                          label: 'Load older orders',
                          kind: AppButtonKind.secondary,
                          busy: c.loadingMore,
                          onPressed: c.loadingMore ? null : c.loadMore,
                        ),
                      ],
                      if (c.loadMoreFailed) ...[
                        const SizedBox(height: AppSpacing.sm),
                        AppBanner.stale(
                          message:
                              c.loadMoreError ?? 'Could not load more orders.',
                          onRetry: c.retryLoadMore,
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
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

class _HeaderBar extends StatelessWidget {
  const _HeaderBar({required this.onRefresh});

  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text(
          'My orders',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 22,
            color: ShodashaTheme.ink,
            letterSpacing: -0.4,
          ),
        ),
        const Spacer(),
        Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.72),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
          ),
          child: IconButton(
            tooltip: 'Refresh orders',
            onPressed: onRefresh,
            icon: const Icon(
              Icons.refresh_rounded,
              color: ShodashaTheme.ink,
              size: 20,
            ),
          ),
        ),
      ],
    );
  }
}

class _DeliveredSummaryCard extends StatelessWidget {
  const _DeliveredSummaryCard({required this.stats});

  final OrderDeliveryStats stats;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.85),
                const Color(0xFFEFF6FF).withValues(alpha: 0.78),
              ],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.95),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: ShodashaTheme.blue.withValues(alpha: 0.12),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(
                    colors: [ShodashaTheme.blue, Color(0xFF0284C7)],
                  ),
                ),
                child: const Icon(
                  Icons.water_drop_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TOTAL JARS DELIVERED',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: Color(0xFF0369A1),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        TweenAnimationBuilder<int>(
                          tween: IntTween(
                            begin: 0,
                            end: stats.totalDeliveredJars,
                          ),
                          duration: Duration(
                            milliseconds: reduceMotion ? 0 : 420,
                          ),
                          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                          builder: (context, val, _) => Text(
                            '$val',
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.6,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'across ${stats.totalDeliveredOrders} ${stats.totalDeliveredOrders == 1 ? 'delivery' : 'deliveries'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (stats.totalRefillJars > 0 ||
                        stats.totalNewJars > 0) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _MiniStatChip(
                            label: '${stats.totalRefillJars} refills',
                          ),
                          if (stats.totalNewJars > 0)
                            _MiniStatChip(
                              label: '${stats.totalNewJars} new jars',
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ShodashaTheme.blue.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Color(0xFF0369A1),
        ),
      ),
    );
  }
}
