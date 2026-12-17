import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'daily_sheet_controller.dart';

class DailySheetScreen extends StatefulWidget {
  const DailySheetScreen({
    super.key,
    required this.controller,
    this.onCommitted,
  });

  final DailySheetController controller;
  final VoidCallback? onCommitted;

  @override
  State<DailySheetScreen> createState() => _DailySheetScreenState();
}

class _DailySheetScreenState extends State<DailySheetScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onUpdate);
    widget.controller.load();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onUpdate);
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSheet() async {
    final ok = await widget.controller.commit();
    if (!mounted) return;
    if (ok) {
      HapticFeedback.mediumImpact();
      widget.onCommitted?.call();
      showAppToast(
        context,
        'Daily ledger saved and synced',
        tone: AppToastTone.success,
      );
    } else if (widget.controller.error != null) {
      showAppToast(context, widget.controller.error!, tone: AppToastTone.error);
    }
  }

  Future<void> _openGuestSheet() async {
    final labelCtrl = TextEditingController();
    final rateCtrl = TextEditingController(text: '28');
    final emptiesCtrl = TextEditingController(text: '0');
    var saleKind = 'guest_order';
    var sku = 'refill_20l';
    var qty = 1;
    var pmode = 'cash';
    String? err;

    await showAppSheet<void>(
      context: context,
      builder: (sCtx) => AppSheetDisposeScope(
        onDispose: () {
          labelCtrl.dispose();
          rateCtrl.dispose();
          emptiesCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (sCtx, setS) {
          final unitRs = int.tryParse(rateCtrl.text.trim()) ?? 28;
          final totalRs = qty * unitRs;
          return AppSheet(
            title: 'Add guest or extra order',
            onClose: () => Navigator.of(sCtx).pop(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<String>(
                  segments: const [
                      ButtonSegment(
                        value: 'guest_order',
                        label: Text('Guest order'),
                      ),
                      ButtonSegment(
                        value: 'extra_order',
                        label: Text('Extra order'),
                      ),
                  ],
                  selected: {saleKind},
                  onSelectionChanged: (v) => setS(() => saleKind = v.first),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Guest / Shop name or note',
                    hintText: 'Walk-in counter, Event tent, etc.',
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SegmentedButton<String>(
                  segments: const [
                      ButtonSegment(
                        value: 'refill_20l',
                        label: Text('20L Refill'),
                      ),
                      ButtonSegment(
                        value: 'container_20l',
                        label: Text('With Jar'),
                      ),
                  ],
                  selected: {sku},
                  onSelectionChanged: (v) => setS(() {
                    sku = v.first;
                    rateCtrl.text = sku == 'container_20l' ? '30' : '28';
                  }),
                ),
                const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.md,
                    crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                      SizedBox(
                        width: 210,
                      child: Row(
                        children: [
                          const Text(
                            'Qty',
                            style: TextStyle(fontWeight: FontWeight.w500),
                          ),
                          const Spacer(),
                            AppStepper(
                              value: qty,
                              min: 1,
                              max: 99,
                              onChanged: (v) => setS(() => qty = v),
                              semanticLabel: 'Quantity',
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 112,
                      child: TextField(
                        controller: rateCtrl,
                        keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                        onChanged: (_) => setS(() => err = null),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Rate (₹)',
                          prefixText: '₹ ',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: emptiesCtrl,
                        keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Empties returned',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cash', label: Text('Cash')),
                    ButtonSegment(value: 'udhaar', label: Text('Udhaar')),
                  ],
                  selected: {pmode == 'upi' ? 'cash' : pmode},
                  onSelectionChanged: (v) => setS(() {
                    pmode = v.first;
                    err = null;
                  }),
                ),
                if (err != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    err!,
                    style: const TextStyle(
                      color: ShodashaTheme.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: 'Add to sheet · ₹$totalRs',
                  kind: AppButtonKind.primary,
                  onPressed: () {
                    final r = int.tryParse(rateCtrl.text.trim());
                    if (r == null || r < 20 || r > 100) {
                      setS(() => err = 'Rate must be ₹20–₹100');
                      return;
                    }
                    final lbl = labelCtrl.text.trim();
                    if (pmode == 'udhaar' && lbl.length < 2) {
                      setS(() => err = 'Enter guest name for Udhaar credit');
                      return;
                    }
                    widget.controller.addDraftGuest(
                      saleKind: saleKind,
                      customerLabel: lbl.isEmpty ? 'Walk-in guest' : lbl,
                      sku: sku,
                      qty: qty,
                        emptiesReturned:
                            int.tryParse(emptiesCtrl.text.trim()) ?? 0,
                      unitPaise: r * 100,
                      paymentMode: pmode,
                    );
                    Navigator.of(sCtx).pop();
                  },
                ),
              ],
            ),
          );
        },
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final rows = c.visibleRows;
    final saved = c.savedTotals;
    final totalJarsToday = (saved['total_jars'] ?? 0) + c.draftTotalJars;
    final cashTodayRs = ((saved['cash_paise'] ?? 0) + c.draftCashPaise) ~/ 100;
    final upiTodayRs = ((saved['upi_paise'] ?? 0) + c.draftUpiPaise) ~/ 100;
    final udhaarTodayRs =
        ((saved['udhaar_paise'] ?? 0) + c.draftUdhaarPaise) ~/ 100;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: AppBar(
        backgroundColor: ShodashaTheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Daily Jar Sheet',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.ink,
              ),
            ),
            if (c.date.isNotEmpty)
              Text(
                c.date,
                style: const TextStyle(
                  fontSize: 12,
                  color: ShodashaTheme.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(64, ShodashaTheme.minTarget),
              ),
              onPressed: _openGuestSheet,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Guest'),
            ),
          ),
          IconButton(
            tooltip: 'Refresh sheet',
            onPressed: c.state == DailySheetState.loading
                ? null
                : () => c.load(),
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: ShodashaTheme.border),
        ),
      ),
      body: Column(
        children: [
          // Filter & Search bar
          Container(
            color: ShodashaTheme.surface,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  onChanged: c.setQuery,
                  decoration: InputDecoration(
                    hintText: 'Search customer or phone',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF5F7FA),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: ShodashaTheme.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: ShodashaTheme.border),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                InkSegmentedBar<DailySheetFilter>(
                  selected: c.filter,
                  onSelected: c.setFilter,
                  options: const [
                    InkSegmentOption(value: DailySheetFilter.all, label: 'All'),
                    InkSegmentOption(
                      value: DailySheetFilter.vendor,
                      label: 'Vendor',
                    ),
                    InkSegmentOption(
                      value: DailySheetFilter.app,
                      label: 'Shodasha',
                    ),
                    InkSegmentOption(
                      value: DailySheetFilter.subscribed,
                      label: 'Monthly Plan',
                        ),
                    ],
                  ),
              ],
            ),
          ),
          Container(height: 1, color: ShodashaTheme.border),

          // Main Excel-like Grid
          Expanded(
            child: switch (c.state) {
              DailySheetState.loading => const Center(
                  child: CircularProgressIndicator(),
                ),
              DailySheetState.error => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(c.error ?? 'Could not load sheet'),
                        const SizedBox(height: 12),
                        AppButton(
                          label: 'Try again',
                          expand: false,
                          onPressed: () => c.load(),
                        ),
                      ],
                    ),
                  ),
                ),
              DailySheetState.loaded => Scrollbar(
                  controller: _scrollCtrl,
                  child: ListView(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (c.draftGuests.isNotEmpty || c.savedSales.isNotEmpty)
                      _buildGuestSection(c),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: 746,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _tableHeader(),
                            for (final row in rows) _customerGridRow(c, row),
                            if (rows.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                  'No matching customers',
                                  style: TextStyle(color: ShodashaTheme.muted),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  ),
                ),
            },
          ),

          // Sticky Custody & Save Footer
          SafeArea(
            top: false,
            child: Container(
              decoration: const BoxDecoration(
                color: ShodashaTheme.surface,
                border: Border(top: BorderSide(color: ShodashaTheme.border)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _FooterStat(label: 'Jars', value: '$totalJarsToday'),
                      _FooterStat(label: 'Cash', value: '₹$cashTodayRs'),
                      _FooterStat(label: 'UPI', value: '₹$upiTodayRs'),
                      _FooterStat(label: 'Due', value: '₹$udhaarTodayRs'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppButton(
                    label: c.dirtyRowCount > 0
                        ? 'Save ${c.dirtyRowCount} entries'
                        : 'No unsaved changes',
                    kind: AppButtonKind.money,
                    busy: c.saving,
                    onPressed: c.dirtyRowCount > 0 && !c.saving
                        ? _saveSheet
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGuestSection(DailySheetController c) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        border: Border.all(color: ShodashaTheme.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Guest & Extra Jar Entries',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final g in c.draftGuests)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  const Text(
                    'DRAFT · ',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${g.customerLabel} · ${g.qty} × ₹${g.unitPaise ~/ 100} (${g.paymentMode.toUpperCase()})',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 16),
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: () => c.removeDraftGuest(g.idempotencyKey),
                  ),
                ],
              ),
            ),
          for (final s in c.savedSales.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.customerLabel.isNotEmpty ? s.customerLabel : s.saleKind} · ${s.qty} jars · ₹${s.totalPaise ~/ 100}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.inkSecondary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text(
                    '${s.paymentMode.toUpperCase()} · ${s.recordedByRole}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tableHeader() {
    return Container(
      color: const Color(0xFFECEFF4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: const Row(
        children: [
          SizedBox(
            width: 170,
            child: Text(
              'Customer',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 128,
            child: Text(
              'Regular',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 128,
            child: Text(
              'Extra',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 128,
            child: Text(
              'Empty',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 84,
            child: Text(
              'Mode',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
          SizedBox(
            width: 84,
            child: Text(
              'Amount',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ShodashaTheme.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _customerGridRow(DailySheetController c, DailySheetCustomerRow row) {
    final highlighted = row.isDirty;
    return Container(
      decoration: BoxDecoration(
        color: highlighted ? const Color(0xFFF0F9FF) : ShodashaTheme.surface,
        border: const Border(bottom: BorderSide(color: ShodashaTheme.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 170,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.ink,
                  ),
                ),
                Text(
                  '${row.isVendorCreated ? "Vendor" : "App"} · Held ${row.held} · Due ₹${row.duesPaise ~/ 100}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.muted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 128,
            child: _CellStepper(
              value: row.draftDeliveryQty,
              onDec: () => c.updateRow(row, (r) {
                if (r.draftDeliveryQty > 0) r.draftDeliveryQty--;
              }),
              onInc: () => c.updateRow(row, (r) => r.draftDeliveryQty++),
            ),
          ),
          SizedBox(
            width: 128,
            child: _CellStepper(
              value: row.draftExtraQty,
              onDec: () => c.updateRow(row, (r) {
                if (r.draftExtraQty > 0) r.draftExtraQty--;
              }),
              onInc: () => c.updateRow(row, (r) => r.draftExtraQty++),
            ),
          ),
          SizedBox(
            width: 128,
            child: _CellStepper(
              value: row.draftEmpties,
              onDec: () => c.updateRow(row, (r) {
                if (r.draftEmpties > 0) r.draftEmpties--;
              }),
              onInc: () => c.updateRow(row, (r) => r.draftEmpties++),
            ),
          ),
          SizedBox(
            width: 84,
            child: Center(
              child: InkWell(
                onTap: () {
                  const modes = ['cash', 'udhaar', 'advance'];
                  final idx = modes.indexOf(row.draftPaymentMode);
                  final next = idx == -1
                      ? modes.first
                      : modes[(idx + 1) % modes.length];
                  c.updateRow(row, (r) => r.draftPaymentMode = next);
                },
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: ShodashaTheme.minTarget,
                    minWidth: 56,
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5F7FA),
                        border: Border.all(color: ShodashaTheme.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        switch (row.draftPaymentMode) {
                          'upi' => 'UPI',
                          'udhaar' => 'Due',
                          'advance' => 'Plan',
                          _ => 'Cash',
                        },
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 84,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '₹${row.draftTotalPaise ~/ 100}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: ShodashaTheme.ink,
                  ),
                ),
                if (row.todayDeliveredJars > 0 || row.todayExtraJars > 0)
                  Text(
                    'Done ${row.todayDeliveredJars + row.todayExtraJars}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: ShodashaTheme.successDark,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CellStepper extends StatelessWidget {
  const _CellStepper({
    required this.value,
    required this.onDec,
    required this.onInc,
  });

  final int value;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        InkWell(
          onTap: value > 0 ? onDec : null,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: ShodashaTheme.minTarget,
            height: ShodashaTheme.minTarget,
            child: Icon(
              Icons.remove_rounded,
              size: 16,
              color: value > 0 ? ShodashaTheme.ink : ShodashaTheme.muted,
            ),
          ),
        ),
        SizedBox(
          width: 32,
          child: Center(
            child: DewFlow(
              value: value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: value > 0 ? FontWeight.w600 : FontWeight.w400,
              color: value > 0 ? ShodashaTheme.blueDark : ShodashaTheme.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        ),
        InkWell(
          onTap: onInc,
          borderRadius: BorderRadius.circular(8),
          child: const SizedBox(
            width: ShodashaTheme.minTarget,
            height: ShodashaTheme.minTarget,
            child: Icon(
              Icons.add_rounded,
              size: 16,
              color: ShodashaTheme.blueDark,
            ),
          ),
        ),
      ],
    );
  }
}

class _FooterStat extends StatelessWidget {
  const _FooterStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: ShodashaTheme.muted),
        ),
        Text(
          value,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: ShodashaTheme.ink,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
