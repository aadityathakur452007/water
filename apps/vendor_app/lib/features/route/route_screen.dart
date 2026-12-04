import 'package:flutter/scheduler.dart';
// Today route sheet: loading header + sequenced stop cards + SKIP list.

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show ApiClient;
import '../../core/cascade.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../core/vendor_locale.dart';
import '../../shared/ui/app_button.dart';
import '../customers/customers_controller.dart';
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

  /// Drawer destinations surfaced as Route sections (Wave 1 shell merge).
  final VoidCallback? onOpenCustomers;
  final VoidCallback? onOpenSync;

  /// 016 dashboard: inline money (c) + can-ledger (d) reuse the tab
  /// controllers — no new fetch shape, no new endpoint.
  final EarningsController? earnings;
  final CustomersController? customers;
  final ApiClient? api;

  @override
  State<RouteScreen> createState() => _RouteScreenState();
}

class _RouteScreenState extends State<RouteScreen> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load();
    // 016: dashboard sections share the tab controllers. One load per
    // screen lifetime; tab visits refetch as before (existing behavior).
    widget.earnings?.addListener(_onChange);
    widget.customers?.addListener(_onChange);
    widget.earnings?.load();
    widget.customers?.load();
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
    widget.earnings?.removeListener(_onChange);
    widget.customers?.removeListener(_onChange);
    super.dispose();
  }

  Future<void> _navigate({required String address, double? lat, double? lng}) async {
    final Uri uri;
    if (lat != null && lng != null) {
      uri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
    } else {
      uri = Uri.parse(
          'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}');
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _stockoutPrompt() async {
    final api = widget.api;
    if (api == null) return;
    final reasonController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: ShodashaTheme.warning),
            SizedBox(width: AppSpacing.sm),
            Text('Stock Khatam (SOS)?'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Agar aapki gaadi me paani khatam ho gaya hai, to system baaki stops ko repool kar dega taaki doosra vendor deliver kar sake.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                labelText: 'Karan (Reason)',
                hintText: 'Jaise: Stock khatam, vehicle problem...',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          AppButton(
            label: 'Report Stockout',
            kind: AppButtonKind.danger,
            expand: false,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );

    if (ok == true && mounted) {
      try {
        final res = await api.reportStockout(reason: reasonController.text.trim());
        final repooled = res['repooled_stops'] ?? 0;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(vtr('स्टॉकआउट रिपोर्ट किया गया। $repooled स्टॉप वापस पूल में गए।', 'Stockout reported. $repooled stops repooled.'))),
          );
          widget.controller.load();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Report failed: $e')),
          );
        }
      }
    }
    reasonController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(vtr('आज का रूट', "Today's route")),
        actions: [
          if (widget.onOpenCustomers != null)
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: 'Customers khojein',
              onPressed: widget.onOpenCustomers,
            ),
          if (widget.api != null)
            IconButton(
              icon: const Icon(Icons.warning_amber_rounded, color: ShodashaTheme.warning),
              tooltip: 'Stock Khatam (SOS)',
              onPressed: _stockoutPrompt,
            ),
          if (c.pendingSync > 0)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                backgroundColor: ShodashaTheme.blueTint,
                label: Text('Sync baaki (${c.pendingSync})'),
                onPressed: widget.onOpenSync,
              ),
            ),
        ],
      ),
      body: _body(c),
    );
  }

  /// Phase 5 §5.5: Pull opens the placed list — each order accepts
  /// single-touch (accept→assign→route reload). Empty pool stays a
  /// snackbar, never a dead sheet.
  Future<void> _pullPlaced(RouteController c) async {
    final n = await c.refreshPlaced();
    if (!mounted) return;
    if (n == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Koi naya placed order nahi')));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PlacedSheet(controller: c),
    );
  }

  Widget _body(RouteController c) {
    switch (c.state) {
      case RouteState.loading:
        // 015 premium: skeleton cards instead of bare spinner.
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                height: 76,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTint.withValues(alpha: 0.5),
                  borderRadius:
                      BorderRadius.circular(ShodashaTheme.radius),
                ),
              ),
          ],
        );
      case RouteState.empty:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.hourglass_empty_rounded,
                  size: 48,
                  color: ShodashaTheme.blue,
                ),
                const SizedBox(height: 16),
                Text(
                  vtr('ऑर्डर की प्रतीक्षा है (Waiting for orders)', 'Waiting for orders'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  vtr(
                    'नए ऑर्डर आते ही यहां दिखाई देंगे।',
                    'New orders assigned to you will appear here automatically.',
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    color: ShodashaTheme.muted,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (c.placed.isNotEmpty) ...[
                  AppButton(
                    label: vtr(
                      'नए ऑर्डर (${c.placed.length}) — स्वीकार करें',
                      'New orders (${c.placed.length}) — accept now',
                    ),
                    kind: AppButtonKind.primary,
                    icon: Icons.download_outlined,
                    onPressed: () => _pullPlaced(c),
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => c.load(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(vtr('रिफ्रेश करें', 'Refresh')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _pullPlaced(c),
                      icon: const Icon(Icons.inbox_outlined, size: 18),
                      label: Text(vtr('नए ऑर्डर देखें', 'Check new orders')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      case RouteState.offline:
      case RouteState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  c.state == RouteState.offline
                      ? Icons.cloud_off_outlined
                      : Icons.error_outline,
                  size: 48,
                  color: ShodashaTheme.muted,
                ),
                const SizedBox(height: 12),
                Text(c.error ?? 'Route load nahi hua',
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => c.load(),
                  child: const Text('Dobara try karein'),
                ),
              ],
            ),
          ),
        );
      case RouteState.loaded:
        break;
    }
    final pendingStops = c.stops
        .where((s) => !s.isDone && !s.isFailed && !s.isCancelled)
        .toList();
    final deliveredStops = c.stops
        .where((s) => s.isDone || s.isFailed || s.isCancelled)
        .toList();

    return RefreshIndicator(
      onRefresh: () => c.load(silent: true),
      child: CascadeScope(
        itemCount: c.stops.length + c.skipped.length,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // 016 dashboard: today strip + one CTA + money + can ledger.
            _todayStrip(c),
            const SizedBox(height: 12),
            // Phase 5 §5.5: Pull lists zone-scoped placed orders for
            // single-touch accept (server gates zone/capacity fail-cheap).
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _pullPlaced(c),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: Text(c.placed.isEmpty
                    ? 'Naye orders dekhein'
                    : 'Naye orders (${c.placed.length}) — accept karein'),
              ),
            ),
            if (c.extraRequests.isNotEmpty) ...[
              const SizedBox(height: 12),
              _extraRequestsCard(c),
            ],
            const SizedBox(height: 12),
            // Loading-sheet header row (section-header rhythm): label left,
            // done/total right, facts below. Same controller data, no tint.
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: ShodashaTheme.border),
                borderRadius:
                    BorderRadius.circular(ShodashaTheme.radius),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Loading sheet',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      Text(
                        '${c.doneCount}/${c.stops.length}',
                        style: const TextStyle(
                            color: ShodashaTheme.muted, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${c.takeFulls} fulls lein • ${c.expectEmpties} khaali expected',
                    style: const TextStyle(
                        color: ShodashaTheme.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Pending',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                Text(
                  '${pendingStops.length}',
                  style: const TextStyle(
                      color: ShodashaTheme.muted, fontSize: 13),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (pendingStops.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'All pending stops completed for today',
                  style: TextStyle(color: ShodashaTheme.muted, fontSize: 13),
                ),
              )
            else
              for (var i = 0; i < pendingStops.length; i++)
                CascadeItem(index: i, child: _stopCard(pendingStops[i])),
            if (deliveredStops.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Delivered',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  Text(
                    '${deliveredStops.length}',
                    style: const TextStyle(
                        color: ShodashaTheme.muted, fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < deliveredStops.length; i++)
                CascadeItem(
                  index: pendingStops.length + i,
                  child: _stopCard(deliveredStops[i]),
                ),
            ],
            if (c.skipped.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('SKIP (pause/late)',
                      style: TextStyle(
                          color: ShodashaTheme.muted,
                          fontWeight: FontWeight.w600)),
                  Text(
                    '${c.skipped.length}',
                    style: const TextStyle(
                        color: ShodashaTheme.muted, fontSize: 13),
                  ),
                ],
              ),
              for (var i = 0; i < c.skipped.length; i++)
                CascadeItem(
                  index: c.stops.length + i,
                  child: _stopCard(c.skipped[i], greyed: true),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// 016 dashboard §3(a): one banner strip + ONE primary CTA per state.
  /// States: outbox non-empty → Sync; else first pending stop → Triple;
  /// else all done → honest text, no fake action. Black 48dp CTA only.
  Widget _todayStrip(RouteController c) {
    final s = summarizeToday(c.stops);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: ShodashaTheme.border),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(vtr('आज का हिसाब', "Today's summary"),
                  style:
                      const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              Text('${s.done}/${s.total}',
                  style: const TextStyle(
                      color: ShodashaTheme.muted, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${s.users} grahak · ${s.jars} jars',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: ShodashaTheme.muted, fontSize: 13),
          ),
          Text(
            'Collect ${rupees(s.collect)} (UPI ${rupees(s.upiCollect)} · COD ${rupees(s.codCollect)})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 8),
          _dashboardCta(c),
          _moneyRow(),
          _ledgerRows(),
        ],
      ),
    );
  }

  Widget _dashboardCta(RouteController c) {
    if (c.pendingSync > 0 && widget.onOpenSync != null) {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: widget.onOpenSync,
          icon: const Icon(Icons.sync_outlined, size: 18),
          label: Text('Sync karein (${c.pendingSync} baaki)'),
        ),
      );
    }
    final pending = c.stops.where((s) => !s.isDone && !s.isFailed && !s.isCancelled).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    if (pending.isNotEmpty) {
      final first = pending.first;
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () => widget.onOpenStop(first),
          icon: const Icon(Icons.inventory_2_outlined, size: 18),
          label: Text(vtr('डिलीवरी: ${first.customerName}', 'Deliver: ${first.customerName}'),
              maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    return Text(vtr('सभी स्टॉप पूरे हो गए', 'All stops completed'),
        style: const TextStyle(color: ShodashaTheme.success, fontSize: 13));
  }

  /// 016 §3(c): inline money, display-only server paise. Shown only when
  /// the earnings controller actually loaded — never invented, never Rs 0
  /// for missing data (real server zeros do render: they are truth).
  Widget _moneyRow() {
    final e = widget.earnings;
    if (e == null || e.state != EarningsState.loaded) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Jama ${rupees(e.cashTotal + e.upiTotal)} '
            '(Cash ${rupees(e.cashTotal)} + UPI ${rupees(e.upiTotal)})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          if (e.flaggedHold > 0)
            Text('${e.flaggedStops} stops review me — ${rupees(e.flaggedHold)} hold par',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: ShodashaTheme.danger, fontSize: 12)),
          Text(vtr('एडमिन क्लियर करने के बाद पेआउट होगा', 'Payout is settled after admin verification'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: ShodashaTheme.muted, fontSize: 12)),
        ],
      ),
    );
  }

  /// 016 §3(d): per-customer can ledger. Only customers with held>0 or
  /// dues>0 render (Q2: zero rows hidden honestly); section hidden when
  /// empty or still loading.
  Widget _ledgerRows() {
    final cu = widget.customers;
    if (cu == null || cu.state != CustomersState.loaded) {
      return const SizedBox.shrink();
    }
    final flagged =
        cu.items.where((v) => v.held > 0 || v.duesPaise > 0).toList();
    if (flagged.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Can ledger',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          for (final v in flagged)
            Text(
              '${v.name} — ${[
                if (v.held > 0) '${v.held} held',
                if (v.duesPaise > 0) '${rupees(v.duesPaise)} baaki',
              ].join(' · ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(color: ShodashaTheme.muted, fontSize: 13),
            ),
        ],
      ),
    );
  }

  Widget _stopCard(RouteStop s, {bool greyed = false}) {
    final failed = s.isFailed;
    final cancelled = s.isCancelled;
    return Opacity(
      opacity: greyed || failed || cancelled ? 0.6 : 1.0,
      // Bordered fact-row shape (reference CustomCard rhythm): seq avatar
      // lead, name + facts, status/nav trailing. Hairline border, no shadow.
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
        child: Material(
          color: cancelled
              ? ShodashaTheme.danger.withValues(alpha: 0.06)
              : ShodashaTheme.bg,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: cancelled ? ShodashaTheme.danger.withValues(alpha: 0.4) : ShodashaTheme.border,
            ),
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
          ),
          child: ListTile(
          minTileHeight: ShodashaTheme.minTarget,
          onTap: greyed ? null : () => widget.onOpenStop(s),
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: cancelled
                ? ShodashaTheme.danger
                : s.isDone
                    ? ShodashaTheme.success
                    : ShodashaTheme.ink,
            foregroundColor: ShodashaTheme.bg,
            child: cancelled
                ? const Icon(Icons.close, color: Colors.white, size: 20)
                : Text('${s.seq}'),
          ),
          title: Text(s.customerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // F8: pickup stops show jars-to-collect, not delivery facts.
              Text(
                  s.returnId.isNotEmpty
                      ? 'Khaali pickup • ${s.emptiesExpected} jars wapas lein'
                      : '${s.fullsExpected} jars • ${s.emptiesExpected} khaali expected • ${rupees(s.totalPaise > 0 ? s.totalPaise : s.cashDuePaise)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
              // Phase 5 §5.2: honest money badge — partial shows the
              // remainder (never the full total again); a sent UPI link
              // asks for verification, never cash.
              if (s.returnId.isEmpty && !cancelled)
                Text(
                  s.isDone && s.cashCollectedPaise > 0
                      ? (s.riderName.isNotEmpty
                          ? 'Rider (${s.riderName}) collected ${rupees(s.cashCollectedPaise)}'
                          : 'Rider collected ${rupees(s.cashCollectedPaise)}')
                      : s.isPaid
                          ? '${s.paymentMode.toUpperCase()} • Paid'
                          : s.isLinkSent
                              ? '${s.paymentMode.toUpperCase()} • UPI link bheja, verify karein'
                              : s.isPartial
                                  ? '${s.paymentMode.toUpperCase()} • Collect ${rupees(s.remainingPaise)} (baaki)'
                                  : (s.totalPaise > 0 || s.cashDuePaise > 0)
                                      ? '${s.paymentMode.toUpperCase()} • Collect ${rupees(s.totalPaise > 0 ? s.totalPaise : s.cashDuePaise)}'
                                      : 'Monthly Plan • ₹0 Cash',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: (s.isDone && s.cashCollectedPaise > 0)
                          ? ShodashaTheme.success
                          : ShodashaTheme.blue,
                      fontWeight: FontWeight.w700,
                      fontSize: 12),
                ),
              if (s.address.isNotEmpty)
                Text(s.address,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              if (!s.isDone && !failed && !cancelled && s.returnId.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      const Icon(Icons.pin_outlined, size: 12, color: ShodashaTheme.blue),
                      const SizedBox(width: 4),
                      Text(
                        vtr('डिलीवरी OTP जरूरी', 'Customer OTP Required at Doorstep'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.blue,
                        ),
                      ),
                    ],
                  ),
                ),
              if (cancelled)
                Text(
                  vtr('ऑर्डर रद्द (Cancelled by Customer)', 'Order Cancelled by Customer'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ShodashaTheme.danger,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                )
              else if (failed)
                const Text(
                  'Failed — admin dobara assign karega',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: ShodashaTheme.danger),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Phase 9 re-verify: deliberately static — every reload
              // passes through RouteState.loading (skeleton), which
              // unmounts this row, so a flip transition could never play;
              // the avatar + row flip plus the jama notice already
              // communicate the state (Operate density over decoration).
              if (cancelled)
                const Icon(Icons.cancel_outlined, color: ShodashaTheme.danger)
              else if (s.isDone)
                const Icon(Icons.check_circle,
                    color: ShodashaTheme.success)
              else if (failed)
                const Icon(Icons.error_outline,
                    color: ShodashaTheme.danger),
              if (s.address.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.navigation_outlined,
                      color: ShodashaTheme.blue),
                  tooltip: 'Navigate karein',
                  constraints: const BoxConstraints(
                      minWidth: 48, minHeight: 48),
                  onPressed: () => _navigate(address: s.address, lat: s.lat, lng: s.lng),
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _extraRequestsCard(RouteController c) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.blueTint.withValues(alpha: 0.45),
        border: Border.all(color: ShodashaTheme.blue.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.water_drop_outlined, size: 18, color: ShodashaTheme.blue),
              const SizedBox(width: 6),
              Text(
                'Extra jar requests (${c.extraRequests.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final req in c.extraRequests) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ShodashaTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${req['customer_name'] ?? 'Customer'} · +${req['requested_qty'] ?? 1} jars',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  if ((req['note'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      req['note'].toString(),
                      style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final ok = await c.decideExtraRequest(
                              (req['id'] ?? '').toString(),
                              false,
                            );
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok ? 'Request declined' : 'Could not update request',
                                ),
                              ),
                            );
                          },
                          child: const Text('Decline'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () async {
                            final ok = await c.decideExtraRequest(
                              (req['id'] ?? '').toString(),
                              true,
                            );
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok ? 'Extra jars approved for today' : 'Could not approve request',
                                ),
                              ),
                            );
                          },
                          child: const Text('Approve'),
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
  }
}

/// Phase 5 §5.5: placed pool bottom sheet — one Accept per order
/// (single-touch accept→assign→route reload). Rebuilds off the
/// controller so accepts refresh the list live.
