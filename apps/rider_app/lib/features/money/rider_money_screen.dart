import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show formatInr, friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import 'rider_money_controller.dart';

class RiderMoneyScreen extends StatefulWidget {
  const RiderMoneyScreen({
    super.key,
    required this.api,
    required this.dutyStatus,
    required this.onSyncedAction,
    this.onRequestCountChanged,
    this.onOpenShift,
  });

  final ApiClient api;
  final String dutyStatus;
  final Future<void> Function({bool silent}) onSyncedAction;
  final ValueChanged<int>? onRequestCountChanged;
  final VoidCallback? onOpenShift;

  @override
  State<RiderMoneyScreen> createState() => _RiderMoneyScreenState();
}

class _RiderMoneyScreenState extends State<RiderMoneyScreen> {
  late final RiderMoneyController _controller = RiderMoneyController(
    api: widget.api,
  );
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onUpdate);
    _load();
  }

  @override
  void didUpdateWidget(covariant RiderMoneyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dutyStatus != widget.dutyStatus) {
      _load(silent: true);
    }
  }

  void _onUpdate() {
    if (!mounted) return;
    setState(() {});
    final reqCount = _controller.summary?.requestedCount;
    if (reqCount != null) {
      widget.onRequestCountChanged?.call(reqCount);
    }
  }

  Future<void> _load({bool silent = false}) => _controller.load(silent: silent);

  @override
  void dispose() {
    _controller.removeListener(_onUpdate);
    _controller.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _isOnDuty =>
      (_controller.summary?.dutyStatus ?? widget.dutyStatus) == 'on_duty';

  Future<void> _openCollectSheet(RiderMoneyCustomer customer) async {
    if (!_isOnDuty) {
      if (widget.onOpenShift != null) {
        widget.onOpenShift!();
      } else {
        showAppToast(
          context,
          'Off duty. Turn on duty in Shift.',
          tone: AppToastTone.error,
        );
      }
      return;
    }
    if (customer.duesPaise <= 0) return;

    final saved = await showAppSheet<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CollectDuesSheet(
        customer: customer,
        controller: _controller,
      ),
    );

    if (saved != null && mounted) {
      await widget.onSyncedAction(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _controller.summary;
    final filtered = _controller.filteredCustomers;

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: ShodashaTheme.blueAccentOf(context),
          onRefresh: _load,
          child: Scrollbar(
            child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Money POS',
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: ShodashaTheme.inkOf(context),
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                Text(
                                  'Cash dues requests, paid status & collections',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ShodashaTheme.mutedOf(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh Money POS',
                            constraints: const BoxConstraints(
                              minWidth: ShodashaTheme.minTarget,
                              minHeight: ShodashaTheme.minTarget,
                            ),
                            onPressed: _controller.loading ? null : _load,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                      ),
                      if (!_isOnDuty) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: ShodashaTheme.warningTintOf(context),
                            border: Border.all(
                              color: ShodashaTheme.warningInkOf(context)
                                  .withValues(alpha: 0.35),
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 18,
                                color: ShodashaTheme.warningInkOf(context),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You are Off Duty. Switch On Duty in the Shift tab to collect cash.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: ShodashaTheme.warningInkOf(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (summary != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        _PosSummaryStrip(summary: summary),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      TextField(
                        controller: _searchCtrl,
                        onChanged: _controller.setQuery,
                        decoration: InputDecoration(
                          hintText: 'Search customer or area',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          suffixIcon: _controller.query.isNotEmpty
                              ? IconButton(
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    _controller.setQuery('');
                                  },
                                  icon: const Icon(Icons.clear, size: 18),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _FilterChipPill(
                              label: 'All (${_controller.customers.length})',
                              selected:
                                  _controller.filter == RiderMoneyFilter.all,
                              onTap: () => _controller.setFilter(
                                RiderMoneyFilter.all,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipPill(
                              label:
                                  'Requested (${summary?.requestedCount ?? 0})',
                              selected:
                                  _controller.filter ==
                                  RiderMoneyFilter.requested,
                              highlight: (summary?.requestedCount ?? 0) > 0,
                              onTap: () => _controller.setFilter(
                                RiderMoneyFilter.requested,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipPill(
                              label: 'Unpaid (${summary?.unpaidCount ?? 0})',
                              selected:
                                  _controller.filter == RiderMoneyFilter.unpaid,
                              onTap: () => _controller.setFilter(
                                RiderMoneyFilter.unpaid,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _FilterChipPill(
                              label: 'Paid (${summary?.paidTodayCount ?? 0})',
                              selected:
                                  _controller.filter == RiderMoneyFilter.paid,
                              onTap: () => _controller.setFilter(
                                RiderMoneyFilter.paid,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_controller.loading && _controller.customers.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_controller.error != null &&
                  _controller.customers.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _controller.error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: ShodashaTheme.mutedOf(context),
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          AppButton(
                            label: 'Retry',
                            expand: false,
                            onPressed: _load,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (filtered.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Center(
                      child: Text(
                        _controller.query.isNotEmpty
                            ? 'No customers match "${_controller.query}"'
                            : 'No customers in this view right now.',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: ShodashaTheme.mutedOf(context),
                        ),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                  ),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (_, i) => _CustomerMoneyRow(
                      customer: filtered[i],
                      onCollect: () => _openCollectSheet(filtered[i]),
                    ),
                  ),
                ),
              if (_controller.recentCollections.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.xs,
                    ),
                    child: Text(
                      "Today's Cash Dues Receipts",
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    MediaQuery.viewPaddingOf(context).bottom + 96,
                  ),
                  sliver: SliverList.separated(
                    itemCount: _controller.recentCollections.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final rec = _controller.recentCollections[i];
                      final successInk = ShodashaTheme.successInkOf(context);
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.surfaceOf(context),
                          border: Border.all(
                            color: ShodashaTheme.borderOf(context),
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.receipt_long_outlined,
                              size: 18,
                              color: successInk,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    rec.customerName,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: ShodashaTheme.inkOf(context),
                                    ),
                                  ),
                                  Text(
                                    'Collected by ${rec.collectorName}'
                                    '${rec.verifiedWithCode ? ' · 4-digit code verified' : ''}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ShodashaTheme.mutedOf(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '+${formatInr(rec.amountPaise)}',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: successInk,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ] else
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: MediaQuery.viewPaddingOf(context).bottom + 96,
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

class _PosSummaryStrip extends StatelessWidget {
  const _PosSummaryStrip({required this.summary});

  final RiderMoneySummary summary;

  @override
  Widget build(BuildContext context) {
    final border = ShodashaTheme.borderOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: _MetricCell(
              label: 'Collected',
              value: formatInr(summary.totalCashCollectedTodayPaise),
              color: ShodashaTheme.successInkOf(context),
            ),
          ),
          Container(width: 1, height: 32, color: border),
          Expanded(
            child: _MetricCell(
              label: 'Pending dues',
              value: formatInr(summary.totalPendingDuesPaise),
              color: ShodashaTheme.warningInkOf(context),
            ),
          ),
          Container(width: 1, height: 32, color: border),
          Expanded(
            child: _MetricCell(
              label: 'Requests',
              value: '${summary.requestedCount}',
              color: ShodashaTheme.blueAccentOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.highlight = false,
  });

  final String label;
  final bool selected;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final successInk = ShodashaTheme.successInkOf(context);
    final successTint = ShodashaTheme.successTintOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? ShodashaTheme.blue
              : highlight
              ? successTint
              : ShodashaTheme.surfaceOf(context),
          border: Border.all(
            color: selected
                ? ShodashaTheme.blue
                : highlight
                ? successInk.withValues(alpha: 0.45)
                : ShodashaTheme.borderOf(context),
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected
                ? Colors.white
                : highlight
                ? successInk
                : ShodashaTheme.inkOf(context),
          ),
        ),
      ),
    );
  }
}

class _CustomerMoneyRow extends StatelessWidget {
  const _CustomerMoneyRow({required this.customer, required this.onCollect});

  final RiderMoneyCustomer customer;
  final VoidCallback onCollect;

  @override
  Widget build(BuildContext context) {
    final isRequested = customer.hasOpenRequest;
    final hasDues = customer.hasDues;
    final successInk = ShodashaTheme.successInkOf(context);
    final successTint = ShodashaTheme.successTintOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    final warningTint = ShodashaTheme.warningTintOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final muted = ShodashaTheme.mutedOf(context);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isRequested ? successTint : ShodashaTheme.surfaceOf(context),
        border: Border.all(
          color: isRequested
              ? successInk.withValues(alpha: 0.45)
              : ShodashaTheme.borderOf(context),
          width: isRequested ? 1.4 : 1,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            customer.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (isRequested)
                          _TagPill(
                            text: 'Pickup req',
                            color: successInk,
                            bg: ShodashaTheme.surfaceElevatedOf(context),
                            border: successInk.withValues(alpha: 0.45),
                          )
                        else if (hasDues)
                          _TagPill(
                            text: 'Unpaid',
                            color: warningInk,
                            bg: warningTint,
                            border: warningInk.withValues(alpha: 0.4),
                          )
                        else if (customer.paidToday)
                          _TagPill(
                            text: 'Paid today',
                            color: successInk,
                            bg: successTint,
                            border: successInk.withValues(alpha: 0.4),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      customer.address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: muted,
                      ),
                    ),
                    if (customer.advancePaise > 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Advance ${formatInr(customer.advancePaise)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: successInk,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    hasDues
                        ? formatInr(customer.duesPaise)
                        : customer.paidToday
                        ? formatInr(customer.paidTodayPaise)
                        : '₹0',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: hasDues
                          ? dangerInk
                          : customer.paidToday
                          ? successInk
                          : muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    hasDues
                        ? 'pending'
                        : customer.paidToday
                        ? 'paid'
                        : 'clear',
                    style: TextStyle(
                      fontSize: 11,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (hasDues) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: onCollect,
                icon: const Icon(Icons.payments_outlined, size: 17),
                label: Text(
                  isRequested ? 'Collect & Verify' : 'Collect Cash',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: isRequested
                      ? const Color(0xFF15803D)
                      : ShodashaTheme.blue,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(124, 42),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({
    required this.text,
    required this.color,
    required this.bg,
    required this.border,
  });

  final String text;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _CollectDuesSheet extends StatefulWidget {
  const _CollectDuesSheet({
    required this.customer,
    required this.controller,
  });

  final RiderMoneyCustomer customer;
  final RiderMoneyController controller;

  @override
  State<_CollectDuesSheet> createState() => _CollectDuesSheetState();
}

class _CollectDuesSheetState extends State<_CollectDuesSheet> {
  late final TextEditingController _amountCtrl;
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  String? _sheetError;
  bool _collected = false;

  bool get _needsCode =>
      widget.customer.activeRequest?.hasVerificationCode == true;

  @override
  void initState() {
    super.initState();
    final customer = widget.customer;
    final defaultPaise = customer.activeRequest != null &&
            customer.activeRequest!.requestedAmountPaise > 0
        ? customer.activeRequest!.requestedAmountPaise.clamp(
            100,
            customer.duesPaise,
          )
        : customer.duesPaise;
    _amountCtrl = TextEditingController(text: '${defaultPaise ~/ 100}');
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _codeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final customer = widget.customer;
    final maxRupees = customer.duesPaise ~/ 100;
    final parsedRupees = int.tryParse(_amountCtrl.text.trim()) ?? 0;
    final enteredPaise = parsedRupees * 100;
    final overCap = enteredPaise > customer.duesPaise;
    final invalidAmt = enteredPaise <= 0 || overCap;
    final codeText = _codeCtrl.text.trim();
    final missingCode = _needsCode && codeText.length != 4;

    final presets = <int>{
      customer.duesPaise,
      if (customer.duesPaise >= 10000) 10000,
      if (customer.duesPaise >= 20000) 20000,
      if (customer.duesPaise >= 50000) 50000,
    }.where((p) => p <= customer.duesPaise).toList()
      ..sort();

    final busy = widget.controller.submitting;
    return PopScope(
      canPop: !busy && !_collected,
      child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                    child: Text(
                      'Collect Cash · ${customer.name}',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: (busy || _collected)
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                customer.address,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  border: Border.all(
                    color: ShodashaTheme.blueAccentOf(context).withValues(alpha: 0.3),
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Verified server pending dues (max allowed)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.blueAccentOf(context),
                        ),
                      ),
                    ),
                    Text(
                      formatInr(customer.duesPaise),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _amountCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() => _sheetError = null),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: 'Cash received (₹)',
                prefixText: '₹ ',
                errorText: overCap
                    ? 'Cannot exceed verified dues (max ₹$maxRupees)'
                    : parsedRupees <= 0 && _amountCtrl.text.isNotEmpty
                    ? 'Enter at least ₹1'
                    : null,
                helperText: 'Max allowed: ₹$maxRupees',
              ),
            ),
            if (presets.length > 1) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final p in presets)
                    ActionChip(
                      label: Text(
                        p == customer.duesPaise
                            ? 'Full ${formatInr(p)}'
                            : formatInr(p),
                      ),
                      onPressed: () => setState(() {
                        _amountCtrl.text = '${p ~/ 100}';
                        _sheetError = null;
                      }),
                    ),
                ],
              ),
            ],
            if (_needsCode) ...[
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _codeCtrl,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _sheetError = null),
                style: const TextStyle(
                  fontSize: 18,
                  letterSpacing: 6,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: const InputDecoration(
                  labelText: 'Customer 4-digit settlement code',
                  hintText: '• • • •',
                  counterText: '',
                  helperText:
                      'Ask the customer for the 4-digit code in their Wallet.',
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _noteCtrl,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'e.g. Paid full cash at doorstep',
                counterText: '',
              ),
            ),
            if (_sheetError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _sheetError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ShodashaTheme.dangerInkOf(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            AppButton(
              label:
                  'Confirm Cash ${enteredPaise > 0 ? formatInr(enteredPaise) : ''}',
              kind: AppButtonKind.primary,
              busy: busy,
              success: _collected,
              busyLabel: 'Recording…',
              successLabel: 'Cash recorded',
              onPressed: busy || _collected || invalidAmt || missingCode
                  ? null
                  : () async {
                      try {
                        final res = await widget.controller.collectCash(
                          customer: customer,
                          amountPaise: enteredPaise,
                          verificationCode: _needsCode ? codeText : null,
                          note: _noteCtrl.text.trim(),
                        );
                        if (!mounted) return;
                        setState(() => _collected = true);
                        await Future<void>.delayed(
                          const Duration(milliseconds: 480),
                        );
                        if (!context.mounted) return;
                        Navigator.of(context).pop(res);
                      } catch (e) {
                        if (mounted) {
                          setState(() {
                            _sheetError = friendlyErrorText(e);
                          });
                        }
                      }
                    },
            ),
          ],
        ),
      ),
      ),
    );
  }
}
