// ignore_for_file: deprecated_member_use

// Donor customer home tab. Visual grammar follows the donor home (teal top
// bar, mode cards, featured jars with real images, purity card); data is the
// real catalog / address / subscription state owned by the 032 controllers.
// Clean, decluttered mobile layout without duplicate profile or cart chrome.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../shared/ui/app_banner.dart';
import '../../shared/ui/incoming_order_sheet.dart';
import '../addresses/address_screen.dart';
import '../booking/booking_controller.dart';
import '../orders/orders_controller.dart';
import 'widgets/featured_products.dart';
import 'widgets/top_bar.dart';
part 'widgets/home_allowance_widgets.dart';
part 'widgets/home_delivery_cards.dart';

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

