// Donor five-tab shell: Home / My Orders / Subscriptions / Wallet / Profile.
//
// This is the only file that composes the donor screens with the proven 032
// controllers. Checkout, address management, tracking, bills, returns and
// subscription actions stay on the same server-backed flows as the 032 app;
// the donor visuals sit on top.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../addresses/address_screen.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_gate.dart';
import '../auth/login_screen.dart';
import '../booking/booking_controller.dart';
import '../booking/booking_sheet.dart';
import '../booking/quote_confirm.dart';
import '../home/customer_home_screen.dart';
import '../home/notifications_screen.dart';
import '../household/household.dart';
import '../orders/orders_controller.dart';
import '../orders/my_orders_screen.dart';
import '../orders/tracking_screen.dart';
import '../profile/donor_profile_screen.dart';
import '../profile/profile_controller.dart';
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
    this.household,
    this.razorpayKeyId = '',
  });

  final ApiClient api;
  final AuthController auth;
  final BookingController booking;
  final AddressController addresses;
  final OrdersController orders;
  final ProfileController profile;
  final HouseholdController? household;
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
  bool _wasAuthed = false;
  bool _showRestored = false;
  bool _retrying = false;
  bool _routeBusy = false;
  bool _openingCheckout = false;
  Timer? _restoredTimer;
  Timer? _resumeTimer;
  Timer? _autoRefreshTimer;
  Timer? _eventsReconnectTimer;
  Timer? _eventsDebounce;
  Timer? _eventsHeartbeat;
  WebSocket? _eventsWs;
  StreamSubscription<dynamic>? _eventsSub;
  int _eventsGen = 0;
  int _eventsReconnectAttempt = 0;
  bool _eventsLive = false;
  int _pollSkipTick = 0;
  DateTime? _lastBackPressTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasOffline = widget.api.offline.value;
    _wasAuthed = widget.auth.isAuthenticated;
    widget.api.offline.addListener(_onOffline);
    widget.auth.addListener(_onAuthChanged);
    if (widget.auth.isAuthenticated &&
        widget.addresses.status == AddrStatus.initial &&
        (widget.household?.state.canViewAddresses ?? true)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.auth.isAuthenticated) widget.addresses.load();
      });
    }
    if (widget.auth.isAuthenticated &&
        widget.household != null &&
        !widget.household!.hasLoaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.auth.isAuthenticated) {
          widget.household!.load(silent: true);
        }
      });
    }
    if (widget.auth.isAuthenticated && widget.api.hasToken) {
      unawaited(_connectEventsWs());
    }
    // Auto-refresh orders every 60s (stretched to 180s when DO sync WS is live).
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted || !widget.auth.isAuthenticated) return;
      if (_eventsLive) {
        _pollSkipTick = (_pollSkipTick + 1) % 3;
        if (_pollSkipTick != 0) return;
      }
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

  Future<void> _connectEventsWs() async {
    if (!mounted || !widget.auth.isAuthenticated || !widget.api.hasToken) {
      return;
    }
    _closeEventsWs();
    final gen = _eventsGen;
    try {
      final res = await widget.api.issueCustomerEventsWsTicket();
      if (!mounted || gen != _eventsGen) return;
      final ticket = (res['ticket'] ?? '').toString();
      if (ticket.isEmpty) return;
      final uri = widget.api.customerEventsWsUri(
        ticket: ticket,
        wsOrigin: res['ws_origin']?.toString(),
      );
      final pending = WebSocket.connect(uri.toString());
      WebSocket sock;
      try {
        sock = await pending.timeout(const Duration(seconds: 8));
      } catch (_) {
        unawaited(pending.then<void>((s) => s.close()).catchError((_) {}));
        if (gen == _eventsGen) _onEventsWsClosed();
        return;
      }
      if (!mounted || gen != _eventsGen) {
        await sock.close();
        return;
      }
      _eventsWs = sock;
      _eventsLive = true;
      _eventsReconnectAttempt = 0;
      _eventsHeartbeat?.cancel();
      _eventsHeartbeat = Timer.periodic(const Duration(seconds: 40), (_) {
        try {
          _eventsWs?.add('ping');
        } catch (_) {}
      });
      _eventsSub = sock.listen(
        (raw) {
          if (!mounted || raw is! String) return;
          try {
            final msg = jsonDecode(raw);
            if (msg is Map && msg['type'] == 'sync') {
              final scope = (msg['scope'] ?? 'orders').toString();
              _eventsDebounce?.cancel();
              _eventsDebounce = Timer(const Duration(milliseconds: 400), () {
                if (!mounted || !widget.auth.isAuthenticated) return;
                if (scope == 'household') {
                  widget.household?.load(silent: true);
                } else if (scope == 'wallet') {
                  _refreshLedger();
                  widget.orders.load(silent: true);
                } else {
                  widget.orders.load(silent: true);
                }
              });
            }
          } catch (_) {}
        },
        onError: (_) {
          if (gen == _eventsGen) _onEventsWsClosed();
        },
        onDone: () {
          if (gen == _eventsGen) _onEventsWsClosed();
        },
        cancelOnError: true,
      );
    } on UnimplementedError {
      // Widget-test API stubs that don't implement events WS stay silent.
    } catch (_) {
      if (gen == _eventsGen) _onEventsWsClosed();
    }
  }

  void _onEventsWsClosed() {
    _closeEventsWs();
    if (!mounted || !widget.auth.isAuthenticated || !widget.api.hasToken) {
      return;
    }
    _eventsReconnectAttempt += 1;
    final delayS = (2 * (1 << (_eventsReconnectAttempt.clamp(0, 4)))).clamp(
      2,
      30,
    );
    _eventsReconnectTimer?.cancel();
    _eventsReconnectTimer = Timer(Duration(seconds: delayS), () {
      if (mounted && widget.auth.isAuthenticated) {
        unawaited(_connectEventsWs());
      }
    });
  }

  void _closeEventsWs() {
    _eventsGen++;
    _eventsLive = false;
    _eventsHeartbeat?.cancel();
    _eventsHeartbeat = null;
    _eventsDebounce?.cancel();
    _eventsDebounce = null;
    _eventsSub?.cancel();
    _eventsSub = null;
    final sock = _eventsWs;
    _eventsWs = null;
    if (sock != null) unawaited(sock.close());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.api.setAppBackground(false);
      if (!widget.auth.isAuthenticated) return;
      _resumeTimer?.cancel();
      // Let Android finish restoring network & evicting dead keep-alive sockets
      // before firing the foreground refresh burst.
      _resumeTimer = Timer(const Duration(milliseconds: 350), () {
        if (!mounted || !widget.auth.isAuthenticated) return;
        widget.household?.load(silent: true);
        widget.orders.load(silent: true);
        widget.booking.refreshRates();
        _refreshLedger();
        if (!_eventsLive) unawaited(_connectEventsWs());
      });
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      widget.api.setAppBackground(true);
      _resumeTimer?.cancel();
      _eventsReconnectTimer?.cancel();
      _closeEventsWs();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.offline.removeListener(_onOffline);
    widget.auth.removeListener(_onAuthChanged);
    _restoredTimer?.cancel();
    _resumeTimer?.cancel();
    _autoRefreshTimer?.cancel();
    _eventsReconnectTimer?.cancel();
    _closeEventsWs();
    for (final c in _tabScrolls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final authed = widget.auth.isAuthenticated;
    if (authed == _wasAuthed) return;
    _wasAuthed = authed;
    if (authed) {
      if (widget.household?.state.canViewAddresses ?? true) {
        unawaited(widget.addresses.load());
      }
      unawaited(widget.orders.load());
      unawaited(widget.profile.load());
      if (widget.household != null) {
        unawaited(widget.household!.load(silent: true));
      }
      unawaited(_refreshLedger());
      unawaited(widget.booking.refreshRates());
      unawaited(_connectEventsWs());
    } else {
      _closeEventsWs();
    }
    setState(() {});
  }

  void _requestLogin({
    AuthMode initialMode = AuthMode.welcome,
    String? promptContext,
  }) {
    if (!AuthGate.requestLogin(
      context,
      initialMode: initialMode,
      promptContext: promptContext,
    )) {
      unawaited(widget.auth.forceLogout());
    }
  }

  void _onOffline() {
    if (!mounted) return;
    final offline = widget.api.offline.value;
    if (offline) {
      _restoredTimer?.cancel();
      setState(() => _showRestored = false);
    } else if (_wasOffline) {
      if (widget.booking.ratesOffline) {
        unawaited(widget.booking.refreshRates());
      }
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
    if (!(widget.household?.state.canAccessWallet ?? true)) return;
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
      await Navigator.of(context)
          .push<void>(MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      _routeBusy = false;
    }
  }

  Future<void> _openAddresses() async {
    if (!widget.auth.isAuthenticated) {
      _requestLogin(
        promptContext: 'Sign in or create an account to save a delivery address.',
      );
      return;
    }
    final hhState = widget.household?.state;
    await _pushRoute(
      AddressScreen(
        controller: widget.addresses,
        readOnly: !(hhState?.canEditAddresses ?? true),
        readOnlyRoleLabel: hhState?.role.displayLabel,
      ),
    );
    if (mounted && (hhState?.canViewAddresses ?? true)) {
      await widget.addresses.load();
    }
  }

  void _openHousehold() {
    if (!widget.auth.isAuthenticated) {
      _requestLogin(
        promptContext: 'Sign in to manage household members.',
      );
      return;
    }
    final hh = widget.household;
    if (hh == null) return;
    unawaited(
      _pushRoute(
        HouseholdScreen(
          controller: hh,
          onMembershipChanged: () async {
            await Future.wait([
              widget.booking.refreshRates(),
              widget.orders.load(silent: true),
              if (hh.state.canViewAddresses) widget.addresses.load(),
            ]);
          },
          onSignedOutAfterLeave: () => widget.auth.logout(),
        ),
      ),
    );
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
    if (!widget.auth.isAuthenticated) {
      _requestLogin(
        promptContext: 'Sign in to view delivery updates & notifications.',
      );
      return;
    }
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
      widget.booking.setContainer(1);
    }
    _openCheckout();
  }

  void _openCart() {
    if (widget.booking.totalJars == 0) {
      showAppToast(
        context,
        'Your cart is empty. Pick a can to start an order.',
        tone: AppToastTone.info,
      );
      return;
    }
    _openCheckout();
  }

  Future<void> _orderProduct({required int container}) async {
    widget.booking.setContainer(container);
    await _openCheckout();
  }

  Future<bool> _confirmExtraJarOrder() async {
    if (!widget.api.hasToken) return true;
    try {
      final subs = await widget.api.listSubscriptions();
      final hasActiveSub = subs.any((s) {
        final canceled = s['canceled_at'] != null;
        final status = (s['status'] ?? '').toString().toLowerCase();
        return !canceled && status == 'active';
      });
      if (!hasActiveSub || !mounted) return true;

      final proceed = await showAppSheet<bool>(
        context: context,
        expandable: false,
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
                      color: ShodashaTheme.softBlueTintOf(ctx),
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
                    ),
                    child: Icon(
                      Icons.water_drop_rounded,
                      color: ShodashaTheme.blueAccentOf(ctx),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Active Subscription Found',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.inkOf(ctx),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'You already receive regular daily water jars under your active subscription plan. '
                'Do you really want to order an extra water jar for this delivery?',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: ShodashaTheme.mutedOf(ctx),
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
    if (_openingCheckout) return;
    final hhState = widget.household?.state;
    if (hhState != null && !hhState.canOrder) {
      showAppToast(
        context,
        householdStrings['ordersReceiverLocked']!,
        tone: AppToastTone.info,
      );
      return;
    }
    final c = widget.booking;
    if (!c.canBook || c.isTanker) {
      showAppToast(
        context,
        'Choose at least one 20L jar.',
        tone: AppToastTone.info,
      );
      return;
    }
    _openingCheckout = true;
    try {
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
        onSignIn: () {
          if (Navigator.of(context).canPop()) Navigator.of(context).pop();
          _requestLogin(
            promptContext: 'Sign in to add your delivery address and place this order.',
          );
        },
      );
    } finally {
      _openingCheckout = false;
    }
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
          showAppToast(
            context,
            'Press back again to exit',
            tone: AppToastTone.info,
            duration: const Duration(seconds: 2),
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
        backgroundColor: ShodashaTheme.bgOf(context),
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
        bottomNavigationBar: LiquidGlassNavBar(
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
    );
  }

  Widget _tabs() => IndexedStack(
    index: _tab.index,
    children: [
      for (final tab in DonorTab.values)
        _mounted.contains(tab)
            ? PrimaryScrollController(
                controller: _tabScrolls[tab]!,
                child: _bodyFor(tab),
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
      showAppToast(
        context,
        ordersStrings['cancelledBanner']!,
        tone: AppToastTone.info,
      );
      unawaited(widget.orders.load());
    }
  }

  Widget _bodyFor(DonorTab tab) => switch (tab) {
    DonorTab.home => DonorHomeTab(
      api: widget.api,
      booking: widget.booking,
      addresses: widget.addresses,
      household: widget.household,
      onInstantOrder: _instantOrder,
      onSubscribe: () => _selectTab(DonorTab.subscriptions),
      onOpenAddresses: _openAddresses,
      onOpenNotifications: _openNotifications,
      onOpenProfile: () => _selectTab(DonorTab.profile),
      onOpenHousehold: _openHousehold,
      onOpenSupport: _openSupport,
      onOpenCart: _openCart,
      orders: widget.orders,
      onOrderProduct: _orderProduct,
      onOpenOrders: () => _selectTab(DonorTab.orders),
      onTrackOrder: _openOrderTracking,
      onMembershipChanged: () async {
        await Future.wait([
          widget.booking.refreshRates(),
          widget.orders.load(silent: true),
          if (widget.household?.state.canViewAddresses ?? true)
            widget.addresses.load(),
        ]);
      },
    ),
    DonorTab.orders => DonorOrdersScreen(
      controller: widget.orders,
      household: widget.household,
      isGuest: !widget.auth.isAuthenticated,
      onSignIn: () => _requestLogin(
        promptContext: 'Sign in to track active deliveries and view past orders.',
      ),
      onSupport: _openSupport,
      onStartOrder: _instantOrder,
    ),
    DonorTab.subscriptions => SubscriptionScreen(
      api: widget.api,
      household: widget.household,
      onOpenWallet: () => _selectTab(DonorTab.wallet),
      onSignIn: () => _requestLogin(
        promptContext: 'Sign in to activate your customized delivery plan.',
      ),
      onAddAddress: _openAddresses,
    ),
    DonorTab.wallet => DonorWalletScreen(
      api: widget.api,
      household: widget.household,
      onOpenSubscriptions: () => _selectTab(DonorTab.subscriptions),
      onSignIn: () => _requestLogin(
        promptContext: 'Sign in to view your jar ledger and receipts.',
      ),
      refreshTick: _walletTick,
    ),
    DonorTab.profile => ListenableBuilder(
      listenable: widget.orders,
      builder: (_, _) => DonorProfileScreen(
        auth: widget.auth,
        controller: widget.profile,
        addressController: widget.addresses,
        household: widget.household,
        orderCount:
            widget.orders.deliveryStats?.totalDeliveredOrders ??
            widget.orders.totalCount,
        onOpenWallet: () => _selectTab(DonorTab.wallet),
        onOpenNotifications: _openNotifications,
        onOpenSupport: _openSupport,
        onOpenSubscriptions: () => _selectTab(DonorTab.subscriptions),
        onOpenHousehold: _openHousehold,
        onSignIn: () => _requestLogin(),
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
    final warningInk = ShodashaTheme.warningInkOf(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: ShodashaTheme.warningTintOf(context),
        border: Border(
          bottom: BorderSide(color: warningInk.withValues(alpha: 0.45)),
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 18,
            color: warningInk,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              "You're offline · Showing saved data",
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: warningInk,
              ),
            ),
          ),
          TextButton(
            onPressed: retrying ? null : onRetry,
            style: TextButton.styleFrom(
              foregroundColor: warningInk,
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
    final isDark = ShodashaTheme.isDark(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [ShodashaTheme.blueTintDark, ShodashaTheme.surfaceDark]
              : const [Color(0xFFE0F2FE), Color(0xFFEFF6FF)],
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline, size: 18, color: accent),
          const SizedBox(width: AppSpacing.sm),
          Text(
            'Back online',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}
