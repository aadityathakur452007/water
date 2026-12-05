// ignore_for_file: deprecated_member_use

// Donor customer home tab. Visual grammar follows the donor home (teal top
// bar, mode cards, featured jars with real images, purity card); data is the
// real catalog / address / subscription state owned by the 032 controllers.
// Clean, decluttered mobile layout without duplicate profile or cart chrome.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_button.dart';
import '../../shared/ui/incoming_order_sheet.dart';
import '../addresses/address_screen.dart';
import '../booking/booking_controller.dart';
import '../orders/orders_controller.dart';
import 'widgets/featured_products.dart';
import 'widgets/top_bar.dart';

class DonorHomeTab extends StatefulWidget {
  const DonorHomeTab({
    super.key,
    required this.api,
    required this.booking,
    required this.addresses,
    required this.onInstantOrder,
    required this.onSubscribe,
    required this.onOpenAddresses,
    required this.onOpenNotifications,
    this.onOpenProfile,
    required this.onOpenSupport,
    this.onOpenCart,
    this.orders,
    required this.onOrderProduct,
    this.onOpenOrders,
    this.onTrackOrder,
  });

  final VoidCallback? onOpenOrders;
  final void Function(String orderId)? onTrackOrder;

  final ApiClient api;
  final BookingController booking;
  final AddressController addresses;
  final VoidCallback onInstantOrder;
  final VoidCallback onSubscribe;
  final VoidCallback onOpenAddresses;
  final VoidCallback onOpenNotifications;
  final VoidCallback? onOpenProfile;
  final VoidCallback onOpenSupport;
  final VoidCallback? onOpenCart;
  final OrdersController? orders;
  final void Function({required int refill, required int container})
  onOrderProduct;

  @override
  State<DonorHomeTab> createState() => _DonorHomeTabState();
}

class _DonorHomeTabState extends State<DonorHomeTab> {
  Map<String, dynamic>? _allowance;
  String _lastOrderSig = '';

  @override
  void initState() {
    super.initState();
    widget.booking.ensureCatalog(HttpCatalogApi(widget.api));
    if (!widget.booking.hasRates) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.booking.refreshRates();
      });
    }
    widget.orders?.addListener(_onOrdersChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadAllowance();
    });
  }

  @override
  void dispose() {
    widget.orders?.removeListener(_onOrdersChanged);
    super.dispose();
  }

  void _onOrdersChanged() {
    final orders = widget.orders;
    if (orders == null || !mounted) return;
    final sig = '${orders.totalCount}:${_findActiveOrder()?.id ?? ''}';
    if (sig != _lastOrderSig) {
      _lastOrderSig = sig;
      _loadAllowance();
    }
  }

  bool get _shouldShowAllowance {
    final a = _allowance;
    if (a == null) return false;
    final remaining = (a['remaining'] as num?)?.toInt() ?? 10;
    final pendingReq = a['pending_request'] as Map<String, dynamic>?;
    return remaining <= 2 || pendingReq != null;
  }

  Future<void> _loadAllowance() async {
    try {
      final addrId = widget.addresses.resolve()?.id;
      final res = await widget.api.dailyAllowance(addressId: addrId);
      if (mounted) setState(() => _allowance = res);
    } catch (_) {}
  }

  Order? _findActiveOrder() {
    final orders = widget.orders;
    if (orders == null) return null;
    for (final o in orders.allOrders) {
      if ((o.state == OrderState.dispatched ||
              o.state == OrderState.assigned ||
              o.state == OrderState.placed ||
              o.state == OrderState.packed) &&
          !o.isStaleDelivery) {
        return o;
      }
    }
    return null;
  }

  String _orderSummary(Order order) {
    final bits = <String>[];
    if (order.refillQty > 0) bits.add('${order.refillQty} × 20L refill');
    if (order.containerQty > 0) bits.add('${order.containerQty} × 20L new jar');
    return bits.isEmpty ? '20L Jar Delivery' : bits.join(' + ');
  }

  void _trackSpecific(Order order) {
    if (widget.onTrackOrder != null) {
      widget.onTrackOrder!(order.id);
    } else {
      widget.onOpenOrders?.call();
    }
  }

  void _handleOrderTap({required int refill, required int container}) {
    final active = _findActiveOrder();
    if (active != null) {
      showIncomingOrderSheet(
        context: context,
        orderSummary: _orderSummary(active),
        statusLine: _arrivalSummary(active),
        onTrackOrder: () => _trackSpecific(active),
      );
      return;
    }
    final remaining = (_allowance?['remaining'] as num?)?.toInt();
    if (remaining != null && remaining <= 0) {
      _openExtraJarSheet();
      return;
    }
    widget.onOrderProduct(refill: refill, container: container);
  }

  Future<void> _openExtraJarSheet() async {
    final addrId = widget.addresses.resolve()?.id;
    if (addrId == null || addrId.isEmpty) {
      widget.onOpenAddresses();
      return;
    }
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _ExtraJarRequestSheet(
        api: widget.api,
        addressId: addrId,
        allowance: _allowance,
        onContactVendor: widget.onOpenSupport,
      ),
    );
    if (sent == true && mounted) {
      await _loadAllowance();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.booking, widget.addresses]),
      builder: (context, _) {
        final selected = widget.addresses.resolve();
        final addressStatus = widget.addresses.status;
        final ratesOffline = widget.booking.ratesOffline;

        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF93C5FD), // Deep sky-water top
                Color(0xFFBAE6FD), // Water sky-blue
                Color(0xFFE0F2FE), // Light sky mist
                ShodashaTheme.bg, // Fades smoothly into page ground
              ],
              stops: [0.0, 0.18, 0.42, 0.68],
            ),
          ),
          child: Column(
            children: [
              DonorTopBar(
              addressLabel: selected?.label,
              addressDetail: selected?.addressLine,
              addressLoading:
                  addressStatus == AddrStatus.loading && selected == null,
              addressError:
                  addressStatus == AddrStatus.error && selected == null,
              addressEmpty:
                  addressStatus == AddrStatus.loaded &&
                  widget.addresses.items.isEmpty,
              onRetryAddress: widget.addresses.load,
              onAddressTap: widget.onOpenAddresses,
              onNotifications: widget.onOpenNotifications,
            ),
            if (ratesOffline)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  0,
                ),
                child: AppBanner.offline(onRetry: widget.booking.refreshRates),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await Future.wait([
                    widget.booking.refreshRates(),
                    widget.addresses.load(),
                    _loadAllowance(),
                  ]);
                },
                child: Scrollbar(
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.viewPaddingOf(context).bottom + 104,
                    ),
                    children: [
                    if (widget.orders != null)
                      AnimatedSize(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                        alignment: Alignment.topCenter,
                        child: ListenableBuilder(
                        listenable: widget.orders!,
                        builder: (context, _) {
                          Order? activeOrder;
                          Order? recentFailedOrder;
                          Order? staleOrder;
                          final now = DateTime.now();
                          for (final o in widget.orders!.allOrders) {
                            if (o.state == OrderState.dispatched ||
                                o.state == OrderState.assigned ||
                                o.state == OrderState.placed ||
                                o.state == OrderState.packed) {
                              if (o.isStaleDelivery) {
                                staleOrder ??= o;
                              } else {
                                activeOrder ??= o;
                              }
                            }
                            if (recentFailedOrder == null &&
                                o.state == OrderState.failed &&
                                o.windowStart.isBefore(now) &&
                                now.difference(o.windowStart).inHours < 24) {
                              recentFailedOrder = o;
                            }
                          }
                          if (staleOrder != null) {
                            return _StaleDeliveryReconciliationCard(
                              order: staleOrder,
                              controller: widget.orders!,
                              onCompleted: () => widget.orders!.refreshOrder(staleOrder!.id),
                            );
                          }
                          if (activeOrder != null) {
                            return _ActiveDeliveryCard(
                              order: activeOrder,
                              onTap: () => _trackSpecific(activeOrder!),
                            );
                          }
                          if (recentFailedOrder != null) {
                            return _FailedDeliveryNoticeCard(
                              order: recentFailedOrder,
                              onTap: widget.onOpenOrders,
                            );
                          }
                          final candidate = widget.orders!.reorderCandidate;
                          if (candidate == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              0,
                              AppSpacing.lg,
                              AppSpacing.md,
                            ),
                            child: _QuickReorderCard(
                              order: candidate,
                              onReorder: () => widget.onOrderProduct(
                                refill: candidate.refillQty,
                                container: candidate.containerQty,
                              ),
                            ),
                          );
                        },
                      ),
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.xs,
                        AppSpacing.lg,
                        AppSpacing.lg,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Pure water, delivered.',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              height: 1.15,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Morning delivery • 7 AM – 12 PM',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.booking.ratesError != null &&
                        widget.booking.rates != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.md,
                          AppSpacing.lg,
                          0,
                        ),
                        child: AppBanner.stale(
                          message: widget.booking.ratesError,
                          onRetry: widget.booking.refreshRates,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      child: FeaturedProductsShowcase(
                        rates: widget.booking.rates,
                        loading: widget.booking.ratesLoading,
                        error: widget.booking.ratesError,
                        onRetry: widget.booking.refreshRates,
                        onOrder: _handleOrderTap,
                      ),
                    ),
                    AnimatedSize(
                      duration: Duration(
                        milliseconds:
                            MediaQuery.disableAnimationsOf(context) ? 0 : 220,
                      ),
                      curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                      child: _shouldShowAllowance
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(
                                AppSpacing.lg,
                                AppSpacing.md,
                                AppSpacing.lg,
                                0,
                              ),
                              child: _DailyAllowanceStrip(
                                allowance: _allowance!,
                                onRequestExtra: _openExtraJarSheet,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      child: _SubscriptionCtaButton(onTap: widget.onSubscribe),
                    ),
                  ],
                  ),
                ),
              ),
            ),
          ],
        ),
        );
      },
    );
  }
}

class _SubscriptionCtaButton extends StatefulWidget {
  const _SubscriptionCtaButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_SubscriptionCtaButton> createState() => _SubscriptionCtaButtonState();
}

class _SubscriptionCtaButtonState extends State<_SubscriptionCtaButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: _pressed ? 95 : 220);
    final curve = _pressed ? Curves.easeOut : const Cubic(0.23, 1.0, 0.32, 1.0);

    return Semantics(
      button: true,
      label: 'Set up daily water delivery',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? 0.97 : 1.0,
          duration: duration,
          curve: curve,
          child: AnimatedContainer(
            duration: duration,
            curve: curve,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: _pressed
                    ? const [Color(0xFF0369A1), Color(0xFF075985)]
                    : const [Color(0xFF0EA5E9), Color(0xFF0284C7)],
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(
                    alpha: _pressed ? 0.16 : 0.28,
                  ),
                  blurRadius: _pressed ? 8 : 16,
                  offset: Offset(0, _pressed ? 2 : 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.calendar_month_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Set up daily water delivery',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Auto-refill every morning · Pause anytime',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFE0F2FE),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSlide(
                  offset: _pressed && !reduceMotion
                      ? const Offset(0.18, 0)
                      : Offset.zero,
                  duration: duration,
                  curve: curve,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DailyAllowanceStrip extends StatelessWidget {
  const _DailyAllowanceStrip({
    required this.allowance,
    required this.onRequestExtra,
  });

  final Map<String, dynamic> allowance;
  final VoidCallback onRequestExtra;

  @override
  Widget build(BuildContext context) {
    final used = (allowance['used_today'] as num?)?.toInt() ?? 0;
    final limit = (allowance['daily_limit'] as num?)?.toInt() ?? 10;
    final remaining = (allowance['remaining'] as num?)?.toInt() ?? 0;
    final pendingReq = allowance['pending_request'] as Map<String, dynamic>?;
    final ratio = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 1.0;
    final atLimit = remaining <= 0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: atLimit
              ? ShodashaTheme.warning.withValues(alpha: 0.45)
              : ShodashaTheme.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                atLimit ? Icons.info_outline_rounded : Icons.water_drop_outlined,
                size: 16,
                color: atLimit ? ShodashaTheme.warning : ShodashaTheme.blue,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  atLimit
                      ? "Today's $limit-jar limit reached"
                      : "Today's jar allowance: $used of $limit used",
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              if (pendingReq != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.blueTint,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Pending vendor',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                )
              else if (atLimit || remaining <= 2)
                TextButton(
                  onPressed: onRequestExtra,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Request extra',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                atLimit ? ShodashaTheme.warning : ShodashaTheme.blue,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtraJarRequestSheet extends StatefulWidget {
  const _ExtraJarRequestSheet({
    required this.api,
    required this.addressId,
    required this.allowance,
    required this.onContactVendor,
  });

  final ApiClient api;
  final String addressId;
  final Map<String, dynamic>? allowance;
  final VoidCallback onContactVendor;

  @override
  State<_ExtraJarRequestSheet> createState() => _ExtraJarRequestSheetState();
}

class _ExtraJarRequestSheetState extends State<_ExtraJarRequestSheet> {
  int _qty = 2;
  final _noteCtrl = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.api.requestExtraJars(
        addressId: widget.addressId,
        requestedQty: _qty,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Extra jar request sent to your vendor'),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message.isNotEmpty
            ? e.message
            : 'Could not send extra jar request';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'Could not send extra jar request';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final limit = (widget.allowance?['daily_limit'] as num?)?.toInt() ?? 10;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottom),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Daily jar limit reached',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'You have reached your $limit-jar limit for today. Ask your vendor to approve extra jars, or contact them directly.',
              style: const TextStyle(
                fontSize: 13.5,
                color: ShodashaTheme.muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Text(
                  'Extra jars needed',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: _qty > 1 ? () => setState(() => _qty--) : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                AnimatedSwitcher(
                  duration: Duration(
                    milliseconds:
                        MediaQuery.disableAnimationsOf(context) ? 0 : 140,
                  ),
                  switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.15),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: Text(
                    '$_qty',
                    key: ValueKey(_qty),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _qty < 20 ? () => setState(() => _qty++) : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note for vendor (optional)',
                hintText: 'e.g. Guests at home today',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: ShodashaTheme.danger, fontSize: 12.5),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop(false);
                      widget.onContactVendor();
                    },
                    icon: const Icon(Icons.call_outlined, size: 18),
                    label: const Text('Call vendor'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _sending ? null : _submit,
                    child: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Send request'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickReorderCard extends StatefulWidget {
  const _QuickReorderCard({required this.order, required this.onReorder});

  final Order order;
  final VoidCallback onReorder;

  @override
  State<_QuickReorderCard> createState() => _QuickReorderCardState();
}

class _QuickReorderCardState extends State<_QuickReorderCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final summary = widget.order.itemSummary.isEmpty
        ? 'last order'
        : widget.order.itemSummary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onReorder();
      },
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.975 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFEFF6FF), Color(0xFFFFFFFF)],
            ),
            border: Border.all(color: const Color(0xFFBAE6FD)),
            boxShadow: [
              BoxShadow(
                color: ShodashaTheme.blue.withValues(alpha: 0.08),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: ShodashaTheme.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.replay_rounded,
                  color: ShodashaTheme.blue,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Reorder last delivery',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: 'Reorder',
                kind: AppButtonKind.primary,
                skyBlue: true,
                expand: false,
                height: 40,
                onPressed: widget.onReorder,
              ),
            ],
          ),
        ),
      ),
    );
  }
}


String _arrivalSummary(Order order) {
  if (order.state == OrderState.placed) {
    return 'Waiting for vendor response · Can arrive today if available, else tomorrow (7 AM – 12 PM)';
  }
  final localWin = order.windowStart.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final winDay = DateTime(localWin.year, localWin.month, localWin.day);
  if (winDay == today) {
    return 'Arriving Today · Morning 7 AM – 12 PM';
  }
  if (winDay == today.add(const Duration(days: 1))) {
    return 'Arriving Tomorrow · Morning 7 AM – 12 PM';
  }
  return 'Morning delivery · 7 AM – 12 PM';
}

class _ActiveDeliveryCard extends StatelessWidget {
  const _ActiveDeliveryCard({
    required this.order,
    this.onTap,
  });

  final Order order;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasOtp = order.deliveryOtp != null && order.deliveryOtp!.isNotEmpty;
    final isDispatched = order.state == OrderState.dispatched;
    final isPlaced = order.state == OrderState.placed;
    final headline = isPlaced
        ? 'Waiting for vendor'
        : isDispatched
            ? 'Out for delivery'
            : orderStateLabel(order.state);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFE0F2FE),
              Color(0xFFFFFFFF),
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isDispatched
                ? ShodashaTheme.blue.withValues(alpha: 0.45)
                : const Color(0xFFBAE6FD),
            width: isDispatched ? 1.4 : 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.10),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isDispatched
                          ? ShodashaTheme.blue
                          : Colors.white.withValues(alpha: 0.90),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaced
                          ? Icons.schedule_rounded
                          : Icons.local_shipping_rounded,
                      color: isDispatched ? Colors.white : ShodashaTheme.blue,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headline,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          _arrivalSummary(order),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF475569),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.blue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      order.itemSummary.isEmpty ? '20L Can' : order.itemSummary,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.blue,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasOtp) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ShodashaTheme.blue.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.pin_rounded,
                        color: ShodashaTheme.blue,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Delivery OTP',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ),
                      Text(
                        order.deliveryOtp!,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.blue,
                          letterSpacing: 4,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (onTap != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: onTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ShodashaTheme.blue,
                      backgroundColor: Colors.white.withValues(alpha: 0.85),
                      side: BorderSide(
                        color: ShodashaTheme.blue.withValues(alpha: 0.35),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.near_me_outlined, size: 18),
                    label: const Text(
                      'Track delivery',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FailedDeliveryNoticeCard extends StatelessWidget {
  const _FailedDeliveryNoticeCard({
    required this.order,
    this.onTap,
  });

  final Order order;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reasonText =
        (order.failureReason != null && order.failureReason!.isNotEmpty)
            ? formatFailureReason(order.failureReason)
            : 'Delivery could not be completed';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: ShodashaTheme.surface,
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
          border: Border.all(
            color: ShodashaTheme.danger.withValues(alpha: 0.35),
            width: 1.2,
          ),
          boxShadow: ShodashaTheme.subtleCardShadow,
        ),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.danger.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    color: ShodashaTheme.danger,
                    size: 18,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DELIVERY ATTEMPT FAILED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.danger,
                          letterSpacing: 0.6,
                        ),
                      ),
                      Text(
                        reasonText,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Our delivery partner was unable to complete the delivery. Tap to view details or contact support.',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(height: AppSpacing.sm),
              AppButton(
                label: 'View order details',
                kind: AppButtonKind.secondary,
                icon: Icons.info_outline_rounded,
                onPressed: onTap,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaleDeliveryReconciliationCard extends StatefulWidget {
  const _StaleDeliveryReconciliationCard({
    required this.order,
    required this.controller,
    required this.onCompleted,
  });

  final Order order;
  final OrdersController controller;
  final VoidCallback onCompleted;

  @override
  State<_StaleDeliveryReconciliationCard> createState() =>
      _StaleDeliveryReconciliationCardState();
}

class _StaleDeliveryReconciliationCardState
    extends State<_StaleDeliveryReconciliationCard> {
  bool _busy = false;

  Future<void> _handleYesReceived() async {
    final isCod = widget.order.paymentMode.toLowerCase() == 'cod';
    bool cashPaid = true;

    if (isCod && widget.order.totalPaise > 0) {
      final picked = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (ctx) {
          bool paid = true;
          return StatefulBuilder(
            builder: (ctx, setS) => Container(
              decoration: const BoxDecoration(
                color: ShodashaTheme.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Doorstep Payment (COD)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Total amount: ₹${(widget.order.totalPaise / 100).toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const Text(
                    'Did you pay cash to the delivery partner?',
                    style: TextStyle(fontSize: 14, color: ShodashaTheme.muted),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RadioListTile<bool>(
                    value: true,
                    groupValue: paid,
                    onChanged: (v) => setS(() => paid = v ?? true),
                    title: const Text('Yes, I paid cash to delivery partner'),
                  ),
                  RadioListTile<bool>(
                    value: false,
                    groupValue: paid,
                    onChanged: (v) => setS(() => paid = v ?? false),
                    title: const Text('No, add to my next water bill'),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: 'Confirm & Complete',
                      onPressed: () => Navigator.of(ctx).pop(paid),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
      if (picked == null || !mounted) return;
      cashPaid = picked;
    }

    setState(() => _busy = true);
    final ok = await widget.controller.confirmDelivery(
      widget.order.id,
      received: true,
      cashPaid: cashPaid,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Delivery confirmed! 20L jar added to your account.'),
          backgroundColor: ShodashaTheme.blue,
        ),
      );
      widget.onCompleted();
    }
  }

  Future<void> _handleNotReceived() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: ShodashaTheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Water Jar Not Delivered',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'We apologize for the delay. How would you like us to proceed?',
              style: TextStyle(fontSize: 13, color: ShodashaTheme.muted),
            ),
            const SizedBox(height: AppSpacing.lg),
            ListTile(
              leading: const Icon(Icons.wb_sunny_outlined, color: ShodashaTheme.blue),
              title: const Text('Deliver Today Morning', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Reschedule to today morning route (7 AM - 12 PM)'),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                side: const BorderSide(color: ShodashaTheme.border),
              ),
              onTap: () => Navigator.of(ctx).pop('reschedule'),
            ),
            const SizedBox(height: AppSpacing.sm),
            ListTile(
              leading: const Icon(Icons.cancel_outlined, color: ShodashaTheme.danger),
              title: const Text('Cancel Order', style: TextStyle(fontWeight: FontWeight.w700, color: ShodashaTheme.danger)),
              subtitle: const Text('Cancel this order with no cancellation fees'),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                side: const BorderSide(color: ShodashaTheme.border),
              ),
              onTap: () => Navigator.of(ctx).pop('cancel'),
            ),
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await widget.controller.confirmDelivery(
      widget.order.id,
      received: false,
      rescheduleToday: action == 'reschedule',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(action == 'reschedule'
              ? 'Order rescheduled for today morning route!'
              : 'Order cancelled successfully.'),
          backgroundColor: ShodashaTheme.ink,
        ),
      );
      widget.onCompleted();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        border: Border.all(color: ShodashaTheme.solarBorder, width: 1.5),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: ShodashaTheme.solarTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.help_outline_rounded, size: 14, color: ShodashaTheme.warning),
                    SizedBox(width: 4),
                    Text(
                      'DELIVERY CHECK',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.warning,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                'Order #${widget.order.id.length > 8 ? widget.order.id.substring(0, 8).toUpperCase() : widget.order.id}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Did you receive your 20L water jar?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Your delivery was scheduled for yesterday. Please confirm if the delivery partner handed over the jar.',
            style: TextStyle(
              fontSize: 12,
              color: ShodashaTheme.muted,
              height: 1.3,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_busy)
            const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()))
          else
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Yes, received',
                    kind: AppButtonKind.primary,
                    icon: Icons.check_circle_outline_rounded,
                    onPressed: _handleYesReceived,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: AppButton(
                    label: 'No, not yet',
                    kind: AppButtonKind.secondary,
                    icon: Icons.highlight_off_rounded,
                    onPressed: _handleNotReceived,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
