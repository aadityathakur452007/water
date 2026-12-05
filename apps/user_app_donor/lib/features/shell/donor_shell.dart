// Donor five-tab shell: Home / My Orders / Subscriptions / Wallet / Profile.
//
// This is the only file that composes the donor screens with the proven 032
// controllers. Checkout, address management, tracking, bills, returns and
// subscription actions stay on the same server-backed flows as the 032 app;
// the donor visuals sit on top.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../shared/ui/app_button.dart';
import '../../shared/ui/liquid_glass_nav_bar.dart';
import '../addresses/address_screen.dart';
import '../auth/auth_controller.dart';
import '../booking/booking_controller.dart';
import '../booking/booking_sheet.dart';
import '../booking/quote_confirm.dart';
import '../home/customer_home_screen.dart';
import '../home/notifications_screen.dart';
import '../orders/orders_controller.dart';
import '../orders/my_orders_screen.dart';
import '../orders/tracking_screen.dart';
import '../profile/donor_profile_screen.dart';
import '../profile/profile_controller.dart';
import '../returns/return_sheet.dart';
import '../subscriptions/subscription_screen.dart';
import '../support/support_screen.dart';
import '../wallet/donor_wallet_screen.dart';

enum DonorTab { home, orders, subscriptions, wallet, profile }

class DonorShell extends StatefulWidget {
  const DonorShell({
    super.key,
    required this.api,
    required this.auth,
    required this.booking,
    required this.addresses,
    required this.orders,
    required this.profile,
    this.razorpayKeyId = '',
  });

  final ApiClient api;
  final AuthController auth;
  final BookingController booking;
  final AddressController addresses;
  final OrdersController orders;
  final ProfileController profile;
  final String razorpayKeyId;

  @override
  State<DonorShell> createState() => _DonorShellState();
}

class _DonorShellState extends State<DonorShell> with WidgetsBindingObserver {
  static const double _maxWidth = 560;

  DonorTab _tab = DonorTab.home;
  int _walletTick = 0;
  final Set<DonorTab> _mounted = {DonorTab.home};
  final Map<DonorTab, ScrollController> _tabScrolls = {
    for (final t in DonorTab.values) t: ScrollController(),
  };

  bool _wasOffline = false;
  bool _showRestored = false;
  bool _retrying = false;
  bool _routeBusy = false;
  Timer? _restoredTimer;
  Timer? _autoRefreshTimer;
  DateTime? _lastBackPressTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasOffline = widget.api.offline.value;
    widget.api.offline.addListener(_onOffline);
    if (widget.addresses.status == AddrStatus.initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.addresses.load();
      });
    }
    // Auto-refresh orders every 60s only when the customer has an active order
    // (cuts idle Worker/D1 load while keeping live delivery status fresh).
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted || !widget.auth.isAuthenticated) return;
      final hasActive = widget.orders.allOrders.any(
        (o) =>
            o.state == OrderState.placed ||
            o.state == OrderState.accepted ||
            o.state == OrderState.picked ||
            o.state == OrderState.packed ||
            o.state == OrderState.assigned ||
            o.state == OrderState.dispatched,
      );
      if (hasActive) {
        widget.orders.load(silent: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.auth.isAuthenticated) {
      widget.orders.load(silent: true);
      _refreshLedger();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.offline.removeListener(_onOffline);
    _restoredTimer?.cancel();
    _autoRefreshTimer?.cancel();
    for (final c in _tabScrolls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onOffline() {
    if (!mounted) return;
    final offline = widget.api.offline.value;
    if (offline) {
      _restoredTimer?.cancel();
      setState(() => _showRestored = false);
    } else if (_wasOffline) {
      setState(() => _showRestored = true);
      _restoredTimer?.cancel();
      _restoredTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _showRestored = false);
      });
    }
    _wasOffline = offline;
  }

  Future<void> _retryOffline() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.api.catalog();
    } catch (_) {
      // Banner stays; each screen keeps its own retry.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _refreshLedger() async {
    if (!mounted || !widget.auth.isAuthenticated) return;
    try {
      final led = await widget.api.ledgerMe();
      if (!mounted || !widget.auth.isAuthenticated) return;
      widget.booking.applyLedger(
        dues: (led['dues'] as num?)?.toInt() ?? 0,
        held: (led['held'] as num?)?.toInt() ?? 0,
        depositPaid:
            (led['wallet_held'] as num?)?.toInt() ??
            (led['deposit_paid'] as num?)?.toInt() ??
            0,
      );
    } catch (_) {
      // Server stays the authority at order commit.
    }
  }

  void _selectTab(DonorTab tab) {
    if (_tab == tab) {
      final scroll = _tabScrolls[tab];
      if (scroll != null && scroll.hasClients && scroll.offset > 0) {
        unawaited(
          scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          ),
        );
      }
      if (tab != DonorTab.wallet) return;
    }
    setState(() {
      _tab = tab;
      _mounted.add(tab);
      if (tab == DonorTab.wallet) _walletTick++;
    });
  }

  Future<void> _pushRoute(Widget page) async {
    if (_routeBusy || !mounted) return;
    _routeBusy = true;
    try {
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      _routeBusy = false;
    }
  }

  Future<void> _openAddresses() async {
    await _pushRoute(AddressScreen(controller: widget.addresses));
    if (mounted) await widget.addresses.load();
  }

  void _openSupport() {
    final delivered = [
      for (final order in widget.orders.allOrders)
        if (order.state == OrderState.delivered)
          SupportOrder(
            id: order.id,
            label:
                '#${order.id.length > 8 ? order.id.substring(0, 8) : order.id}'
                '${order.itemSummary.isEmpty ? '' : ' · ${order.itemSummary}'}',
            deliveredAt: order.createdAt,
          ),
    ];
    unawaited(_pushRoute(SupportScreen(api: widget.api, orders: delivered)));
  }

  void _openTracking(String orderId) {
    unawaited(
      _pushRoute(
        TrackingScreen(
          controller: widget.orders,
          orderId: orderId,
          onSupport: _openSupport,
        ),
      ),
    );
  }

  void _openNotifications() {
    unawaited(
      _pushRoute(
        DonorNotificationsScreen(
          api: widget.api,
          orders: widget.orders,
          onOpenOrder: _openTracking,
          onOpenSubscriptions: () {
            Navigator.of(context).pop();
            _selectTab(DonorTab.subscriptions);
          },
        ),
      ),
    );
  }

  void _instantOrder() {
    if (widget.booking.totalJars == 0) {
      widget.booking.setRefill(1);
      widget.booking.setContainer(0);
    }
    _openCheckout();
  }

  void _openCart() {
    if (widget.booking.totalJars == 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Your cart is empty. Pick a can to start an order.'),
          ),
        );
      return;
    }
    _openCheckout();
  }

  Future<void> _orderProduct({
    required int refill,
    required int container,
  }) async {
    widget.booking.setRefill(refill);
    widget.booking.setContainer(container);
    await _openCheckout();
  }

  Future<bool> _confirmExtraJarOrder() async {
    try {
      final subs = await widget.api.listSubscriptions();
      final hasActiveSub = subs.any((s) {
        final canceled = s['canceled_at'] != null;
        final status = (s['status'] ?? '').toString().toLowerCase();
        return !canceled && status == 'active';
      });
      if (!hasActiveSub || !mounted) return true;

      final proceed = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: ShodashaTheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(ShodashaTheme.radiusSheet),
          ),
        ),
        builder: (ctx) => Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    ),
                    child: const Icon(Icons.water_drop_rounded, color: ShodashaTheme.blue, size: 24),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  const Expanded(
                    child: Text(
                      'Active Subscription Found',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              const Text(
                'You already receive regular daily water jars under your active subscription plan. '
                'Do you really want to order an extra water jar for this delivery?',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: ShodashaTheme.muted,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Yes, Order Extra Jar',
                kind: AppButtonKind.primary,
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                label: 'Manage My Subscription Plan',
                kind: AppButtonKind.secondary,
                onPressed: () {
                  Navigator.of(ctx).pop(false);
                  _selectTab(DonorTab.subscriptions);
                },
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
          ),
        ),
      );
      return proceed == true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _openCheckout() async {
    final c = widget.booking;
    if (!c.canBook || c.isTanker) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose at least one 20L jar.')),
      );
      return;
    }
    final shouldProceed = await _confirmExtraJarOrder();
    if (!shouldProceed || !mounted) return;

    unawaited(_refreshLedger());
    await showCheckoutSheet(
      context,
      controller: c,
      api: widget.api,
      razorpayKeyId: widget.razorpayKeyId,
      address: widget.addresses.resolve(),
      onChangeAddress: () {
        Navigator.of(context).pop();
        _openAddresses();
      },
      onDone: (result) {
        Navigator.of(context).pop();
        widget.orders.load();
        showOrderConfirm(
          context,
          result: result,
          onTrackOrder: () => _selectTab(DonorTab.orders),
          onOpenSubscriptions: () => _selectTab(DonorTab.subscriptions),
        );
        _refreshLedger();
      },
      onSignIn: () => unawaited(widget.auth.forceLogout()),
    );
  }

  Future<ReturnAddress?> _pickReturnAddress(BuildContext sheetContext) async {
    if (widget.addresses.items.isEmpty) {
      await Navigator.of(sheetContext).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AddressScreen(controller: widget.addresses),
        ),
      );
      if (!sheetContext.mounted || widget.addresses.items.isEmpty) return null;
    }
    final chosen = await showModalBottomSheet<AddressEntry>(
      context: sheetContext,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Text(
                'Pickup address',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            for (final a in widget.addresses.items)
              ListTile(
                leading: const Icon(
                  Icons.location_on_outlined,
                  color: ShodashaTheme.blue,
                ),
                title: Text(a.label),
                subtitle: Text(a.addressLine),
                onTap: () => Navigator.of(ctx).pop(a),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return null;
    return ReturnAddress(
      id: chosen.id,
      label: '${chosen.label} · ${chosen.addressLine}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab != DonorTab.home) {
          _selectTab(DonorTab.home);
          return;
        }
        final now = DateTime.now();
        if (_lastBackPressTime == null ||
            now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
          _lastBackPressTime = now;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('Press back again to exit'),
                duration: Duration(seconds: 2),
              ),
            );
          return;
        }
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        } else {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: ShodashaTheme.bg,
        extendBody: true,
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxWidth),
              child: Column(
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: widget.api.offline,
                    builder: (_, offline, _) => offline
                        ? _OfflineStrip(
                            retrying: _retrying,
                            onRetry: _retryOffline,
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (_showRestored) const _RestoredStrip(),
                  Expanded(child: _tabs()),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxWidth),
              child: LiquidGlassNavBar(
                selectedIndex: _tab.index,
                onDestinationSelected: (i) => _selectTab(DonorTab.values[i]),
                items: const [
                  LiquidNavItem(
                    icon: Icons.home_outlined,
                    selectedIcon: Icons.home_rounded,
                    label: 'Home',
                  ),
                  LiquidNavItem(
                    icon: Icons.receipt_long_outlined,
                    selectedIcon: Icons.receipt_long_rounded,
                    label: 'Orders',
                  ),
                  LiquidNavItem(
                    icon: Icons.calendar_month_outlined,
                    selectedIcon: Icons.calendar_month_rounded,
                    label: 'Plans',
                  ),
                  LiquidNavItem(
                    icon: Icons.account_balance_wallet_outlined,
                    selectedIcon: Icons.account_balance_wallet_rounded,
                    label: 'Wallet',
                  ),
                  LiquidNavItem(
                    icon: Icons.person_outline_rounded,
                    selectedIcon: Icons.person_rounded,
                    label: 'Profile',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabs() => IndexedStack(
    index: _tab.index,
    children: [
      for (final tab in DonorTab.values)
        _mounted.contains(tab)
            ? AnimatedOpacity(
                opacity: _tab == tab ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                child: PrimaryScrollController(
                  controller: _tabScrolls[tab]!,
                  child: _bodyFor(tab),
                ),
              )
            : const SizedBox.shrink(),
    ],
  );

  Future<void> _openOrderTracking(String orderId) async {
    final cancelled = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => TrackingScreen(
          controller: widget.orders,
          orderId: orderId,
          onSupport: _openSupport,
        ),
      ),
    );
    if (cancelled == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ordersStrings['cancelledBanner']!)),
      );
      unawaited(widget.orders.load());
    }
  }

  Widget _bodyFor(DonorTab tab) => switch (tab) {
    DonorTab.home => DonorHomeTab(
      api: widget.api,
      booking: widget.booking,
      addresses: widget.addresses,
      onInstantOrder: _instantOrder,
      onSubscribe: () => _selectTab(DonorTab.subscriptions),
      onOpenAddresses: _openAddresses,
      onOpenNotifications: _openNotifications,
      onOpenProfile: () => _selectTab(DonorTab.profile),
      onOpenSupport: _openSupport,
      onOpenCart: _openCart,
      orders: widget.orders,
      onOrderProduct: _orderProduct,
      onOpenOrders: () => _selectTab(DonorTab.orders),
      onTrackOrder: _openOrderTracking,
    ),
    DonorTab.orders => DonorOrdersScreen(
      controller: widget.orders,
      onSupport: _openSupport,
      onStartOrder: _instantOrder,
    ),
    DonorTab.subscriptions => SubscriptionScreen(
      api: widget.api,
      onOpenWallet: () => _selectTab(DonorTab.wallet),
      onSignIn: () => unawaited(widget.auth.forceLogout()),
      onAddAddress: _openAddresses,
    ),
    DonorTab.wallet => DonorWalletScreen(
      api: widget.api,
      onOpenSubscriptions: () => _selectTab(DonorTab.subscriptions),
      pickAddress: _pickReturnAddress,
      refreshTick: _walletTick,
    ),
    DonorTab.profile => ListenableBuilder(
      listenable: widget.orders,
      builder: (_, _) => DonorProfileScreen(
        auth: widget.auth,
        controller: widget.profile,
        addressController: widget.addresses,
        orderCount: widget.orders.totalCount,
        onOpenWallet: () => _selectTab(DonorTab.wallet),
        onOpenNotifications: _openNotifications,
        onOpenSupport: _openSupport,
        onOpenSubscriptions: () => _selectTab(DonorTab.subscriptions),
      ),
    ),
  };
}

class _OfflineStrip extends StatelessWidget {
  const _OfflineStrip({required this.retrying, required this.onRetry});

  final bool retrying;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: ShodashaTheme.solarTint,
        border: Border(bottom: BorderSide(color: ShodashaTheme.solar)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off_outlined,
            size: 18,
            color: ShodashaTheme.warning,
          ),
          const SizedBox(width: AppSpacing.sm),
          const Expanded(
            child: Text(
              "You're offline · Showing saved data",
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: ShodashaTheme.warning,
              ),
            ),
          ),
          TextButton(
            onPressed: retrying ? null : onRetry,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.warning,
              minimumSize: const Size(48, ShodashaTheme.minTarget),
            ),
            child: retrying
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _RestoredStrip extends StatelessWidget {
  const _RestoredStrip();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFE0F2FE), Color(0xFFEFF6FF)],
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: const Row(
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 18,
            color: ShodashaTheme.blue,
          ),
          SizedBox(width: AppSpacing.sm),
          Text(
            'Back online',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.blue,
            ),
          ),
        ],
      ),
    );
  }
}
