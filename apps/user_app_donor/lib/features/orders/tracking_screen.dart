// S5 — Tracking screen (custom 4-step solid dots + connectors, no live dot).
// Contract §4.4 + user-flows flow 3 (window + rider + call, map only near
// arrival — never in v1).
//
// Ported from apps/user_app_legacy_flutter F4 with the donor status
// treatment on tokens only — teal tracker + live banners, slate inset for
// the delivery-code chip, tint schedule row. Frozen on purpose: the
// delivery-code reveal behavior + strings, every order/status string, and the
// verification/poll wiring (60s backoff → 300s cap).
//
// States.md covered: loading (tracker-shaped skeleton), error + retry,
// refreshing (poll), live/assigned banners, failed/rejected/cancelled,
// delivered, action busy, dialer/WhatsApp launch failure.
//
// Visibility matrix: pre-dispatch → Cancel + Reschedule (confirm dialogs);
// dispatched → WhatsApp CTA only; delivered → help row + rate once
// (auto-popup on first view + manual button); cancelled → none.
//
// `onSupport` is the nullable S8 complaints door (no feature-folder import);
// the rating sheet shows its complaint shortcut only when it is wired.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../../shared/ui/status_pill.dart';

import 'package:shodasha_core/shodasha_core.dart';

import 'bill_screen.dart';
import 'orders_controller.dart';
import 'rating_sheet.dart';

part 'widgets/tracking_cards.dart';

String _dayLabel(DateTime d) {
  return '${kShortWeekdays[d.weekday - 1]}, ${d.day} ${kShortMonths[d.month - 1]}';
}

String _shortDayLabel(DateTime d) {
  return '${kShortWeekdays[d.weekday - 1]} ${d.day}';
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Order detail + tracker. Polls via [OrdersController.startTracking].
class TrackingScreen extends StatefulWidget {
  const TrackingScreen({
    super.key,
    required this.controller,
    required this.orderId,
    this.onSupport,
  });

  final OrdersController controller;
  final String orderId;
  final VoidCallback? onSupport;

  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen>
    with WidgetsBindingObserver {
  CancelReason _cancelReason = CancelReason.changedMind;
  bool _ratingShown = false;
  bool _detailLoading = false;
  DateTime _now = DateTime.now();
  Timer? _codeTimer;
  String? _reissueError;
  bool _pushingBill = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _detailLoading = widget.controller.findById(widget.orderId) == null;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.controller.refreshOrder(widget.orderId);
      // A fast back can dispose this screen mid-refresh; never arm a poll
      // loop for a screen that is already gone.
      if (!mounted) return;
      if (_detailLoading) {
        setState(() => _detailLoading = false);
      }
      widget.controller.startTracking(widget.orderId);
      _maybeAutoRate();
      _syncCodeTimer();
    });
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    _maybeAutoRate();
    _syncCodeTimer();
  }

  /// A 24h code needs a visible rollover while this screen stays open, but a
  /// per-second timer would be wasteful. Recompute a few times a minute and
  /// immediately on app resume.
  void _syncCodeTimer() {
    final order = widget.controller.findById(widget.orderId);
    final needsTick =
        order != null &&
        order.deliveryCodeState == 'active' &&
        order.deliveryCodeExpiresAt != null &&
        order.deliveryCodeExpiresAt!.isAfter(DateTime.now());
    if (!needsTick) {
      _codeTimer?.cancel();
      _codeTimer = null;
      return;
    }
    _codeTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _syncCodeTimer();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _now = DateTime.now());
      _syncCodeTimer();
      widget.controller.resumeTracking();
      widget.controller.refreshOrder(widget.orderId);
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      widget.controller.pauseTracking();
    }
  }

  /// Detail-only retry: re-read this order instead of the whole list.
  Future<void> _retryDetail() async {
    if (_detailLoading) return;
    setState(() => _detailLoading = true);
    await widget.controller.refreshOrder(widget.orderId);
    if (!mounted) return;
    setState(() => _detailLoading = false);
  }

  Future<void> _reissueCode() async {
    if (widget.controller.reissueBusy) return;
    setState(() => _reissueError = null);
    final result = await widget.controller.reissueDeliveryCode(widget.orderId);
    if (!mounted) return;
    if (result.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('New code ready.')));
      return;
    }
    setState(() => _reissueError = result.message);
  }

  void _maybeAutoRate() {
    if (_ratingShown || !mounted) return;
    final order = widget.controller.findById(widget.orderId);
    if (order == null) return;
    if (!widget.controller.shouldAutoPrompt(order)) return;
    _ratingShown = true;
    widget.controller.markRatingPrompted(order.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showRatingSheet(
        context,
        widget.controller,
        order,
        onSupport: widget.onSupport,
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _codeTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.stopTracking();
    super.dispose();
  }

  String get _shortOrderRef {
    final id = widget.orderId.trim();
    return id.length > 8 ? id.substring(0, 8).toUpperCase() : id;
  }

  Future<void> _confirmCancel(Order order) async {
    _cancelReason = CancelReason.changedMind;
    final ok = await showAppSheet<bool>(
      context: context,
      builder: (ctx) => _CancelOrderSheet(
        order: order,
        initialReason: _cancelReason,
        onReasonChanged: (r) => _cancelReason = r,
      ),
    );
    if (ok != true || !mounted) return;
    final done = await widget.controller.cancel(order.id, _cancelReason.code);
    if (!mounted) return;
    if (done) {
      widget.controller.stopTracking();
      Navigator.of(context).pop(true);
      return;
    }
    final errorMsg =
        widget.controller.cancelErrorMessage ?? ordersStrings['cancelFailed']!;
    showAppToast(context, errorMsg, tone: AppToastTone.error);
  }

  Future<void> _confirmReschedule(Order order) async {
    final days = nextServiceDays();
    if (days.isEmpty) return;
    final picked = await showAppSheet<DateTime>(
      context: context,
      builder: (ctx) {
        var selectedDay = days.first;
        final initialSlots = serviceSlotsForDay(selectedDay);
        RescheduleSlot? selected = initialSlots.isNotEmpty
            ? initialSlots.first
            : null;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final slots = serviceSlotsForDay(selectedDay);
            selected ??= slots.isNotEmpty ? slots.first : null;
            return AppSheet(
              title: ordersStringsHi['rescheduleTitle']!,
              onClose: () => Navigator.of(ctx).pop(),
              footer: _BlueGradientButton(
                label: 'Confirm new time',
                onPressed: selected == null
                    ? null
                    : () => Navigator.of(ctx).pop(selected!.start),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Choose a day',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final day in days) ...[
                          ChoiceChip(
                            label: Text(_shortDayLabel(day)),
                            selected: _sameDay(day, selectedDay),
                            showCheckmark: false,
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                            selectedColor: ShodashaTheme.softBlueTintOf(ctx),
                            backgroundColor: ShodashaTheme.bgOf(ctx),
                            side: BorderSide(
                              color: _sameDay(day, selectedDay)
                                  ? ShodashaTheme.blueAccentOf(ctx)
                                  : ShodashaTheme.borderOf(ctx),
                            ),
                            labelStyle: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _sameDay(day, selectedDay)
                                  ? ShodashaTheme.blueAccentOf(ctx)
                                  : ShodashaTheme.inkOf(ctx),
                            ),
                            onSelected: (_) => setSheet(() {
                              selectedDay = day;
                              final s = serviceSlotsForDay(day);
                              selected = s.isNotEmpty ? s.first : null;
                            }),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    '${_dayLabel(selectedDay)} · Choose a Window',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (slots.isEmpty)
                    Text(
                      'No delivery windows left for this day — pick another day.',
                      style: TextStyle(
                        color: ShodashaTheme.mutedOf(ctx),
                        fontSize: 13,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final slot in slots)
                          ChoiceChip(
                            label: Text(slot.label),
                            selected: selected?.start == slot.start,
                            showCheckmark: false,
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                            selectedColor: ShodashaTheme.softBlueTintOf(ctx),
                            backgroundColor: ShodashaTheme.bgOf(ctx),
                            side: BorderSide(
                              color: selected?.start == slot.start
                                  ? ShodashaTheme.blueAccentOf(ctx)
                                  : ShodashaTheme.borderOf(ctx),
                            ),
                            labelStyle: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: selected?.start == slot.start
                                  ? ShodashaTheme.blueAccentOf(ctx)
                                  : ShodashaTheme.inkOf(ctx),
                            ),
                            onSelected: (_) => setSheet(() => selected = slot),
                          ),
                      ],
                    ),
                ],
              ),
            );
          },
        );
      },
    );
    if (picked == null || !mounted) return;
    final done = await widget.controller.reschedule(order.id, picked);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          done
              ? ordersStringsHi['rescheduled']!
              : ordersStringsHi['rescheduleFailed']!,
        ),
      ),
    );
  }

  Future<void> _openWhatsApp(Order order) async {
    final opened = await widget.controller.openWhatsApp('order ${order.id}');
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(ordersStringsHi['whatsappFail']!)));
    }
  }

  Future<void> _openBill(Order order) async {
    if (_pushingBill) return;
    _pushingBill = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => BillScreen(order: order)),
      );
    } finally {
      _pushingBill = false;
    }
  }

  Future<void> _callRider(Order order) async {
    final phone = order.riderPhone;
    if (phone == null || phone.isEmpty) return;
    final opened = await widget.controller.openDialer(phone);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ordersStringsHi['callFail']!)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 250),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                SkyWaterPageHeader(
                  title: 'Track order',
                  subtitle: '#$_shortOrderRef',
                  showBack: true,
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, _) {
                      final order = widget.controller.findById(widget.orderId);
                      if (order == null) {
                        if (_detailLoading ||
                            widget.controller.status ==
                                OrdersListStatus.loading) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 24),
                            child: _TrackingSkeleton(),
                          );
                        }
                        if (widget.controller.detailNotFound) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: AppStateView.empty(
                              icon: Icons.receipt_long_outlined,
                              title: 'Order no longer available',
                              message:
                                  'This order may have been removed or is not linked to your account.',
                              actionLabel: 'Back to Orders',
                              onAction: () => Navigator.of(context).maybePop(),
                            ),
                          );
                        }
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: AppStateView.error(
                            isNetwork: widget.controller.detailOffline,
                            title: widget.controller.detailOffline
                                ? null
                                : 'Could not load this order',
                            message: widget.controller.detailServerError
                                ? 'Server problem — try again in a moment.'
                                : null,
                            onRetry: _retryDetail,
                          ),
                        );
                      }
                      return Scrollbar(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            0,
                            24,
                            MediaQuery.viewPaddingOf(context).bottom + 24,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _HeaderCard(order: order),
                              if (widget.controller.detailFailed) ...[
                                const SizedBox(height: AppSpacing.sm),
                                _StaleBanner(
                                  offline: widget.controller.detailOffline,
                                  server: widget.controller.detailServerError,
                                  busy: _detailLoading,
                                  onRetry: _retryDetail,
                                ),
                              ],
                              ..._deliveryCodeSection(order),
                              const SizedBox(height: AppSpacing.md),
                              if (order.state == OrderState.cancelled)
                                _FlatBanner(
                                  text: ordersStringsHi['cancelledBanner']!,
                                )
                              else if (order.state == OrderState.failed)
                                _FlatBanner(
                                  text:
                                      (order.failureReason != null &&
                                          order.failureReason!.isNotEmpty)
                                      ? 'Delivery could not be completed: ${formatFailureReason(order.failureReason)}'
                                      : ordersStringsHi['failedBanner']!,
                                  isError: true,
                                )
                              else if (order.state == OrderState.rejected)
                                _FlatBanner(
                                  text: ordersStringsHi['rejectedBanner']!,
                                )
                              else if (trackerStep(order.state) >= 0)
                                RepaintBoundary(
                                  child: _FourStepTracker(
                                    step: trackerStep(order.state),
                                  ),
                                )
                              else
                                _FlatBanner(
                                  text: ordersStringsHi['deliveredBanner']!,
                                ),
                              const SizedBox(height: AppSpacing.md),
                              _WindowCard(order: order),
                              if (order.stopsAhead != null &&
                                  (order.state == OrderState.dispatched ||
                                      order.state == OrderState.assigned)) ...[
                                const SizedBox(height: AppSpacing.sm),
                                _LiveStopsAheadBanner(
                                  stopsAhead: order.stopsAhead!,
                                  order: order,
                                ),
                              ],
                              if (order.riderName != null &&
                                  order.state != OrderState.failed &&
                                  order.state != OrderState.cancelled &&
                                  order.state != OrderState.rejected) ...[
                                const SizedBox(height: AppSpacing.sm),
                                RepaintBoundary(
                                  child: _RiderCard(
                                    order: order,
                                    liveFreshness:
                                        widget.controller.liveFreshness,
                                    liveAgeSeconds:
                                        widget.controller.liveAgeSeconds,
                                    liveLat: widget.controller.liveLat,
                                    liveLng: widget.controller.liveLng,
                                    liveTrail: widget.controller.liveTrail,
                                    liveHeadingDeg:
                                        widget.controller.liveHeadingDeg,
                                    liveSpeedMps:
                                        widget.controller.liveSpeedMps,
                                    destinationLat:
                                        widget.controller.liveDestinationLat,
                                    destinationLng:
                                        widget.controller.liveDestinationLng,
                                    rasterTileUrl:
                                        widget.controller.liveRasterTileUrl,
                                    onCall: () => _callRider(order),
                                  ),
                                ),
                              ],
                              const SizedBox(height: AppSpacing.sm),
                              _BillRow(
                                order: order,
                                onOpen: () => _openBill(order),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _ActionsFor(
                                order: order,
                                busy: widget.controller.actionBusy,
                                onCancel: () => _confirmCancel(order),
                                onReschedule: () => _confirmReschedule(order),
                                onWhatsApp: () => _openWhatsApp(order),
                                onRate: () => showRatingSheet(
                                  context,
                                  widget.controller,
                                  order,
                                  onSupport: widget.onSupport,
                                ),
                                onCall: () => _callRider(order),
                                onSupport: widget.onSupport,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Text(
                                widget.controller.liveStreamConnected
                                    ? 'Live delivery stream connected · Backup sync every ${widget.controller.pollSeconds}s'
                                    : 'Status updates automatically every ${widget.controller.pollSeconds}s',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                                textAlign: TextAlign.center,
                              ),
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

  /// The delivery code is the single secret shown only on tracking. `none`
  /// hides the whole chip; every other state gets explicit copy.
  List<Widget> _deliveryCodeSection(Order order) {
    var state = order.deliveryCodeStateAt(_now);
    if (state == 'active' &&
        (order.deliveryOtp == null || order.deliveryOtp!.isEmpty)) {
      state = 'unavailable';
    }
    if (state == 'none') return const [];

    final locallyExpired =
        state == 'expired' && order.deliveryCodeState == 'active';
    final needsNewCode = const {
      'expired',
      'locked',
      'unavailable',
    }.contains(state);
    // The server gate is authoritative; a local 24h rollover also offers the
    // action so the user is never stuck waiting for a poll.
    final canReissue =
        order.state == OrderState.dispatched &&
        needsNewCode &&
        (order.deliveryCodeReissueAvailable || locallyExpired);

    return [
      const SizedBox(height: 12),
      _DeliveryCodeCard(
        state: state,
        code: order.deliveryOtp,
        expiresAt: order.deliveryCodeExpiresAt,
        now: _now,
        busy: widget.controller.reissueBusy,
        showReissue: canReissue,
        isExtraJarOrder: order.isExtraJarOrder,
        itemSummary: order.itemSummary,
        error: _reissueError,
        onReissue: _reissueCode,
      ),
    ];
  }
}

class _BlueGradientButton extends StatefulWidget {
  const _BlueGradientButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  State<_BlueGradientButton> createState() => _BlueGradientButtonState();
}

class _BlueGradientButtonState extends State<_BlueGradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onPressed != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTap: enabled
          ? () {
              HapticFeedback.lightImpact();
              widget.onPressed!();
            }
          : null,
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.97 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: Container(
          width: double.infinity,
          height: 50,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: enabled
                ? const LinearGradient(
                    colors: [Color(0xFF0EA5E9), ShodashaTheme.blue],
                  )
                : null,
            color: enabled ? null : ShodashaTheme.borderOf(context),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: ShodashaTheme.blue.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: enabled ? Colors.white : ShodashaTheme.mutedOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _CancelOrderSheet extends StatefulWidget {
  const _CancelOrderSheet({
    required this.order,
    required this.initialReason,
    required this.onReasonChanged,
  });

  final Order order;
  final CancelReason initialReason;
  final ValueChanged<CancelReason> onReasonChanged;

  @override
  State<_CancelOrderSheet> createState() => _CancelOrderSheetState();
}

class _CancelOrderSheetState extends State<_CancelOrderSheet> {
  late CancelReason _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialReason;
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.sizeOf(context);
    final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = viewBottom > 20 ? viewBottom : 20.0;
    final hasRider =
        widget.order.state == OrderState.assigned ||
        widget.order.state == OrderState.dispatched;

    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final inkSec = ShodashaTheme.inkSecondaryOf(context);
    final border = ShodashaTheme.borderOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final isDark = ShodashaTheme.isDark(context);

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.height * 0.88),
        child: Container(
          decoration: BoxDecoration(
            color: ShodashaTheme.surfaceOf(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: [
              BoxShadow(
                color: isDark ? const Color(0x52000000) : const Color(0x260F172A),
                blurRadius: 24,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          child: Scrollbar(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(20, 10, 20, bottomPad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: border,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          ordersStringsHi['cancelTitle']!,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: ink,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        tooltip: 'Close',
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: hasRider
                          ? ShodashaTheme.warningTintOf(context)
                          : ShodashaTheme.dangerTintOf(context),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (hasRider ? warningInk : dangerInk)
                            .withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          hasRider
                              ? Icons.local_shipping_outlined
                              : Icons.info_outline_rounded,
                          size: 17,
                          color: hasRider ? warningInk : dangerInk,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasRider
                                ? 'A delivery partner is assigned. Cancelling alerts the rider and vendor immediately.'
                                : 'Select a reason below. Cancelling updates the vendor immediately.',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: hasRider ? warningInk : dangerInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final r in CancelReason.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selected = r);
                          widget.onReasonChanged(r);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: _selected == r
                                ? ShodashaTheme.dangerTintOf(context)
                                : ShodashaTheme.surfaceElevatedOf(context),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _selected == r
                                  ? dangerInk
                                  : border,
                              width: _selected == r ? 1.4 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _selected == r
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_off_rounded,
                                size: 18,
                                color: _selected == r
                                    ? dangerInk
                                    : muted,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  r.label,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: _selected == r
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        Navigator.of(context).pop(true);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: ShodashaTheme.danger,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        ordersStringsHi['cancelConfirm']!,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    height: ShodashaTheme.minTarget,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: inkSec,
                      ),
                      child: Text(
                        ordersStringsHi['cancelKeep']!,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
