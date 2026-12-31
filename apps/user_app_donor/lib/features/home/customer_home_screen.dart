// ignore_for_file: deprecated_member_use

// Donor customer home tab. Visual grammar follows the donor home (teal top
// bar, mode cards, featured jars with real images, purity card); data is the
// real catalog / address / subscription state owned by the 032 controllers.
// Clean, decluttered mobile layout without duplicate profile or cart chrome.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_core/shodasha_core.dart';
import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/incoming_order_sheet.dart';
import '../addresses/address_screen.dart';
import '../booking/booking_controller.dart';
import '../household/household.dart';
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
    this.household,
    required this.onInstantOrder,
    required this.onSubscribe,
    required this.onOpenAddresses,
    required this.onOpenNotifications,
    this.onOpenProfile,
    this.onOpenHousehold,
    required this.onOpenSupport,
    this.onOpenCart,
    this.orders,
    required this.onOrderProduct,
    this.onOpenOrders,
    this.onTrackOrder,
    this.onMembershipChanged,
  });

  final VoidCallback? onOpenOrders;
  final void Function(String orderId)? onTrackOrder;
  final Future<void> Function()? onMembershipChanged;

  final ApiClient api;
  final BookingController booking;
  final AddressController addresses;
  final HouseholdController? household;
  final VoidCallback onInstantOrder;
  final VoidCallback onSubscribe;
  final VoidCallback onOpenAddresses;
  final VoidCallback onOpenNotifications;
  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenHousehold;
  final VoidCallback onOpenSupport;
  final VoidCallback? onOpenCart;
  final OrdersController? orders;
  final void Function({required int container}) onOrderProduct;

  @override
  State<DonorHomeTab> createState() => _DonorHomeTabState();
}

class _DonorHomeTabState extends State<DonorHomeTab> {
  Map<String, dynamic>? _allowance;
  String _lastOrderSig = '';

  @override
  void initState() {
    super.initState();
    final canOrder = widget.household?.state.canOrder ?? true;
    if (canOrder) {
      widget.booking.ensureCatalog(HttpCatalogApi(widget.api));
      if (!widget.booking.hasRates || widget.api.hasToken) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.booking.refreshRates();
        });
      }
    }
    widget.orders?.addListener(_onOrdersChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (widget.household?.state.canOrder ?? true)) {
        _loadAllowance();
      }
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
    if (!widget.api.hasToken) return;
    if (!(widget.household?.state.canOrder ?? true)) return;
    try {
      final addrId = widget.addresses.resolve()?.id;
      final res = await widget.api.dailyAllowance(addressId: addrId);
      widget.booking.applyAllowance(res);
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
    final total = order.containerQty + order.refillQty;
    return total > 0 ? '$total × 20L Water Container' : '20L Jar Delivery';
  }

  void _trackSpecific(Order order) {
    if (widget.onTrackOrder != null) {
      widget.onTrackOrder!(order.id);
    } else {
      widget.onOpenOrders?.call();
    }
  }

  void _handleOrderTap({required int container}) {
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
    widget.onOrderProduct(container: container);
  }

  Future<void> _openExtraJarSheet() async {
    final addrId = widget.addresses.resolve()?.id;
    if (addrId == null || addrId.isEmpty) {
      widget.onOpenAddresses();
      return;
    }
    final sent = await showAppSheet<bool>(
      context: context,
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
      listenable: Listenable.merge([
        widget.booking,
        widget.addresses,
        if (widget.household != null) widget.household!,
      ]),
      builder: (context, _) {
        final hhState = widget.household?.state;
        final canOrder = hhState?.canOrder ?? true;
        final selected = widget.addresses.resolve();
        final addressStatus = widget.addresses.status;
        final ratesOffline = widget.booking.ratesOffline;

        final rates = widget.booking.rates;

        return Stack(
          children: [
            ColoredBox(
              color: ShodashaTheme.bgOf(context),
              child: const SizedBox.expand(),
            ),
            const AmbientWaterCanvas(height: 360),
            SafeArea(
              bottom: false,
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
                    onAddressTap: (hhState == null || hhState.canViewAddresses)
                        ? widget.onOpenAddresses
                        : (widget.onOpenHousehold ?? widget.onOpenAddresses),
                    onNotifications: widget.onOpenNotifications,
                  ),
                  if (ratesOffline)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppGrid.page,
                        AppGrid.x1,
                        AppGrid.page,
                        0,
                      ),
                      child: AppBanner.offline(
                        onRetry: widget.booking.refreshRates,
                      ),
                    ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () async {
                        await Future.wait([
                          if (canOrder) widget.booking.refreshRates(),
                          if (hhState == null || hhState.canViewAddresses)
                            widget.addresses.load(),
                          if (canOrder) _loadAllowance(),
                          if (widget.household != null)
                            widget.household!.load(silent: true),
                        ]);
                      },
                      child: Scrollbar(
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.only(
                            bottom:
                                MediaQuery.viewPaddingOf(context).bottom + 112,
                          ),
                          children: [
                        if (hhState?.pendingInvite != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              0,
                              AppSpacing.lg,
                              AppSpacing.md,
                            ),
                            child: HouseholdInviteBanner(
                              invite: hhState!.pendingInvite!,
                              busy: widget.household!.busy,
                              onAccept: () async {
                                final err = await widget.household!
                                    .acceptInvite(hhState.pendingInvite!.id);
                                if (!context.mounted) return;
                                if (err != null) {
                                  showAppToast(
                                    context,
                                    err,
                                    tone: AppToastTone.error,
                                  );
                                  return;
                                }
                                await widget.onMembershipChanged?.call();
                                if (!context.mounted) return;
                                showAppToast(
                                  context,
                                  'Joined ${hhState.pendingInvite!.headName}\'s household',
                                  tone: AppToastTone.success,
                                );
                              },
                              onDecline: () async {
                                final ok = await showConfirmSheet(
                                  context: context,
                                  title: householdStrings['declineTitle']!,
                                  message: householdStrings['declineBody']!,
                                  confirmLabel:
                                      householdStrings['declineConfirm']!,
                                  cancelLabel: 'Keep',
                                  destructive: true,
                                );
                                if (ok != true || !context.mounted) return;
                                final err = await widget.household!
                                    .declineInvite(hhState.pendingInvite!.id);
                                if (!context.mounted) return;
                                showAppToast(
                                  context,
                                  err ?? 'Invite declined',
                                  tone: err != null
                                      ? AppToastTone.error
                                      : AppToastTone.info,
                                );
                              },
                            ),
                          ),
                        if (hhState != null &&
                            !hhState.isHead &&
                            !hhState.isPendingInvite)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              0,
                              AppSpacing.lg,
                              AppSpacing.sm,
                            ),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onOpenHousehold,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                  vertical: AppSpacing.sm,
                                ),
                                decoration: BoxDecoration(
                                  color: ShodashaTheme.surfaceOf(
                                    context,
                                  ).withValues(alpha: 0.9),
                                  borderRadius: BorderRadius.circular(
                                    ShodashaTheme.radius,
                                  ),
                                  border: Border.all(
                                    color: ShodashaTheme.borderOf(context),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.group_outlined,
                                      size: 18,
                                      color: ShodashaTheme.blueAccentOf(
                                        context,
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.sm),
                                    Expanded(
                                      child: Text(
                                        '${hhState.role.displayLabel} · ${hhState.headName ?? 'Household'}',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: ShodashaTheme.inkOf(context),
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: ShodashaTheme.mutedOf(context),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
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
                                      now.difference(o.windowStart).inHours <
                                          24) {
                                    recentFailedOrder = o;
                                  }
                                }
                                if (staleOrder != null) {
                                  return _StaleDeliveryReconciliationCard(
                                    order: staleOrder,
                                    controller: widget.orders!,
                                    canManageMoney:
                                        widget.household?.state.canOrder ??
                                        true,
                                    onCompleted: () => widget.orders!
                                        .refreshOrder(staleOrder!.id),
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
                                final candidate =
                                    widget.orders!.reorderCandidate;
                                if (candidate == null) {
                                  return const SizedBox.shrink();
                                }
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
                                      container:
                                          candidate.containerQty +
                                          candidate.refillQty,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppGrid.page,
                            AppGrid.x1,
                            AppGrid.page,
                            AppGrid.x2,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              HeroMetricBlock(
                                eyebrow: 'Morning Hydration',
                                value: rates != null
                                    ? formatInr(rates.containerPaise)
                                    : '₹30',
                                unit: '/ 20L jar',
                              ),
                              const SizedBox(height: AppGrid.x2),
                              Text(
                                'Pure water, delivered.',
                                style: ShodashaType.titleOf(context),
                              ),
                              const SizedBox(height: AppGrid.iconGap),
                              Text(
                                'Morning delivery • 7 AM – 12 PM',
                                style: ShodashaType.bodyOf(context).copyWith(
                                  color: ShodashaTheme.inkSecondaryOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.booking.ratesError != null &&
                            widget.booking.rates != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppGrid.page,
                              AppGrid.x2,
                              AppGrid.page,
                              0,
                            ),
                            child: AppBanner.stale(
                              message: widget.booking.ratesError,
                              onRetry: widget.booking.refreshRates,
                            ),
                          ),
                        if (widget.booking.rates?.bannerEnabled == true &&
                            widget.booking.rates!.bannerTitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppGrid.page,
                              0,
                              AppGrid.page,
                              AppGrid.x3,
                            ),
                            child: _CmsAnnouncementBanner(
                              rates: widget.booking.rates!,
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppGrid.page,
                          ),
                          child: canOrder
                              ? FeaturedProductsShowcase(
                                  rates: widget.booking.rates,
                                  loading: widget.booking.ratesLoading,
                                  error: widget.booking.ratesError,
                                  onRetry: widget.booking.refreshRates,
                                  onOrder: _handleOrderTap,
                                )
                              : CapabilityLockedBanner(
                                  title: 'Viewing doorstep deliveries',
                                  message:
                                      householdStrings['ordersReceiverLocked']!,
                                  roleLabel: hhState?.role.displayLabel,
                                ),
                        ),
                        AnimatedSize(
                          duration: Duration(
                            milliseconds:
                                MediaQuery.disableAnimationsOf(context)
                                ? 0
                                : 220,
                          ),
                          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                          child: _shouldShowAllowance
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    AppGrid.page,
                                    AppGrid.x2,
                                    AppGrid.page,
                                    0,
                                  ),
                                  child: _DailyAllowanceStrip(
                                    allowance: _allowance!,
                                    onRequestExtra: _openExtraJarSheet,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        const SizedBox(height: AppGrid.x2),
                        if (canOrder)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppGrid.page,
                            ),
                            child: _SubscriptionCtaButton(
                              onTap: widget.onSubscribe,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CmsAnnouncementBanner extends StatelessWidget {
  const _CmsAnnouncementBanner({required this.rates});

  final CatalogRates rates;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final (accent, icon) = switch (rates.bannerTone) {
      'offer' => (const Color(0xFF10B981), Icons.local_offer_rounded),
      'warning' => (const Color(0xFFF59E0B), Icons.campaign_rounded),
      _ => (ShodashaTheme.blueAccentOf(context), Icons.info_outline_rounded),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.35 : 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rates.bannerTitle,
                  style: ShodashaType.bodyOf(context).copyWith(
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                if (rates.bannerSubtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    rates.bannerSubtitle,
                    style: ShodashaType.microOf(context),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
