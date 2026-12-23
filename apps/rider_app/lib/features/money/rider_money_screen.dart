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
      HapticFeedback.mediumImpact();
      final col = (saved['collected_paise'] as num?)?.toInt() ?? 0;
      final rem = (saved['remaining_dues_paise'] as num?)?.toInt() ?? 0;
      showAppToast(
        context,
        rem == 0
            ? 'Cleared ${formatInr(col)} cash dues for ${customer.name}'
            : 'Collected ${formatInr(col)} (${formatInr(rem)} remaining)',
        tone: AppToastTone.success,
      );
      await widget.onSyncedAction(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _controller.summary;
    final filtered = _controller.filteredCustomers;

    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: ShodashaTheme.blue,
          onRefresh: _load,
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
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Money POS',
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: ShodashaTheme.ink,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                Text(
                                  'Cash dues requests, paid status & collections',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ShodashaTheme.muted,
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
                            color: const Color(0xFFFFFBEB),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 18,
                                color: Color(0xFFB45309),
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You are Off Duty. Switch On Duty in the Shift tab to collect cash.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (summary != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            Expanded(
                              child: _PosKpiTile(
                                label: 'Collected today',
                                value: formatInr(
                                  summary.totalCashCollectedTodayPaise,
                                ),
                                caption:
                                    'Dues ${formatInr(summary.duesCollectedTodayPaise)} · '
                                    'Stops ${formatInr(summary.deliveryCashTodayPaise)}',
                                accent: const Color(0xFF15803D),
                                bg: const Color(0xFFF0FDF4),
                                border: const Color(0xFFBBF7D0),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: _PosKpiTile(
                                label: 'Pending dues',
                                value: formatInr(summary.totalPendingDuesPaise),
                                caption:
                                    '${summary.unpaidCount} unpaid · '
                                    '${summary.requestedCount} pickup req',
                                accent: ShodashaTheme.blue,
                                bg: const Color(0xFFEFF6FF),
                                border: const Color(0xFFBFDBFE),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      TextField(
                        controller: _searchCtrl,
                        onChanged: _controller.setQuery,
                        decoration: InputDecoration(
                          hintText: 'Search customer name, phone or address',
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
                            style: const TextStyle(
                              color: ShodashaTheme.muted,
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
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: ShodashaTheme.muted,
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
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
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
                        color: ShodashaTheme.ink,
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
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.surface,
                          border: Border.all(color: ShodashaTheme.border),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.receipt_long_outlined,
                              size: 18,
                              color: Color(0xFF15803D),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    rec.customerName,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: ShodashaTheme.ink,
                                    ),
                                  ),
                                  Text(
                                    'Collected by ${rec.collectorName}'
                                    '${rec.verifiedWithCode ? ' · 4-digit code verified' : ''}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: ShodashaTheme.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '+${formatInr(rec.amountPaise)}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF15803D),
                                fontFeatures: [FontFeature.tabularFigures()],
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
    );
  }
}

class _PosKpiTile extends StatelessWidget {
  const _PosKpiTile({
    required this.label,
    required this.value,
    required this.caption,
    required this.accent,
    required this.bg,
    required this.border,
  });

  final String label;
  final String value;
  final String caption;
  final Color accent;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.ink,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: ShodashaTheme.muted),
          ),
        ],
      ),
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
              ? const Color(0xFFF0FDF4)
              : ShodashaTheme.surface,
          border: Border.all(
            color: selected
                ? ShodashaTheme.blue
                : highlight
                ? const Color(0xFF86EFAC)
                : ShodashaTheme.border,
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
                ? const Color(0xFF15803D)
                : ShodashaTheme.ink,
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

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isRequested ? const Color(0xFFF0FDF4) : ShodashaTheme.surface,
        border: Border.all(
          color: isRequested ? const Color(0xFF86EFAC) : ShodashaTheme.border,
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
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (isRequested)
                          _TagPill(
                            text: 'Pickup requested · Code',
                            color: const Color(0xFF15803D),
                            bg: Colors.white,
                            border: const Color(0xFF86EFAC),
                          )
                        else if (hasDues)
                          const _TagPill(
                            text: 'Unpaid',
                            color: Color(0xFFB45309),
                            bg: Color(0xFFFFFBEB),
                            border: Color(0xFFFDE68A),
                          )
                        else if (customer.paidToday)
                          const _TagPill(
                            text: 'Paid today',
                            color: Color(0xFF15803D),
                            bg: Color(0xFFF0FDF4),
                            border: Color(0xFFBBF7D0),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${customer.address}${customer.phone.isNotEmpty ? ' · ${customer.phone}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    if (customer.advancePaise > 0)
                      Text(
                        'Advance credit ${formatInr(customer.advancePaise)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF15803D),
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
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
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: hasDues
                          ? ShodashaTheme.danger
                          : customer.paidToday
                          ? const Color(0xFF15803D)
                          : ShodashaTheme.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    hasDues
                        ? 'pending dues'
                        : customer.paidToday
                        ? 'paid today'
                        : 'clear',
                    style: const TextStyle(
                      fontSize: 11,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (isRequested && customer.activeRequest!.note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Note: ${customer.activeRequest!.note}',
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF166534),
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          if (hasDues) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (customer.paidTodayPaise > 0)
                  Expanded(
                    child: Text(
                      'Paid today: ${formatInr(customer.paidTodayPaise)} cash',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF15803D),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                FilledButton.icon(
                  onPressed: onCollect,
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: Text(
                    isRequested ? 'Collect & Verify' : 'Collect Cash',
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: isRequested
                        ? const Color(0xFF15803D)
                        : ShodashaTheme.blue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(128, 44),
                  ),
                ),
              ],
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

    return SafeArea(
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
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              customer.address,
              style: const TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.muted,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                border: Border.all(
                  color: ShodashaTheme.blue.withValues(alpha: 0.25),
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Verified server pending dues (max allowed)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.blue,
                      ),
                    ),
                  ),
                  Text(
                    formatInr(customer.duesPaise),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ShodashaTheme.ink,
                      fontFeatures: [FontFeature.tabularFigures()],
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
                style: const TextStyle(
                  fontSize: 12.5,
                  color: ShodashaTheme.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            AppButton(
              label: widget.controller.submitting
                  ? 'Recording…'
                  : 'Confirm Cash ${enteredPaise > 0 ? formatInr(enteredPaise) : ''}',
              kind: AppButtonKind.primary,
              onPressed: widget.controller.submitting || invalidAmt || missingCode
                  ? null
                  : () async {
                      try {
                        final res = await widget.controller.collectCash(
                          customer: customer,
                          amountPaise: enteredPaise,
                          verificationCode: _needsCode ? codeText : null,
                          note: _noteCtrl.text.trim(),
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
    );
  }
}
