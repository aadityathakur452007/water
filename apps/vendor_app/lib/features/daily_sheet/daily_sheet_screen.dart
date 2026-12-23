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
      showAppToast(
        context,
        widget.controller.error!,
        tone: AppToastTone.error,
      );
    }
  }

  Future<void> _openGuestSheet() async {
    final labelCtrl = TextEditingController();
    final rateCtrl = TextEditingController(text: '30');
    final emptiesCtrl = TextEditingController(text: '0');
    var saleKind = 'guest_order';
    const sku = 'container_20l';
    var qty = 1;
    var pmode = 'cash';
    String? err;

    await showAppSheet<void>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final unitRs = int.tryParse(rateCtrl.text.trim()) ?? 30;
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
                    ButtonSegment(value: 'guest_order', label: Text('Guest order')),
                    ButtonSegment(value: 'extra_order', label: Text('Extra order')),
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
                const Text(
                  '20L Water Container',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Text(
                            'Qty',
                            style: TextStyle(fontWeight: FontWeight.w500),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: qty > 1 ? () => setS(() => qty--) : null,
                            icon: const Icon(Icons.remove_circle_outline, size: 20),
                          ),
                          Text(
                            '$qty',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          IconButton(
                            onPressed: () => setS(() => qty++),
                            icon: const Icon(Icons.add_circle_outline, size: 20),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    SizedBox(
                      width: 112,
                      child: TextField(
                        controller: rateCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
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
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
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
                    ButtonSegment(value: 'upi', label: Text('UPI')),
                  ],
                  selected: {pmode == 'upi' ? 'upi' : 'cash'},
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
                      emptiesReturned: int.tryParse(emptiesCtrl.text.trim()) ?? 0,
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
    );
    labelCtrl.dispose();
    rateCtrl.dispose();
    emptiesCtrl.dispose();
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
            onPressed: c.state == DailySheetState.loading ? null : () => c.load(),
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
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final opt in const [
                        (DailySheetFilter.all, 'All'),
                        (DailySheetFilter.vendor, 'Vendor'),
                        (DailySheetFilter.app, 'Shodasha'),
                        (DailySheetFilter.subscribed, 'Monthly Plan'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(opt.$2),
                            selected: c.filter == opt.$1,
                            onSelected: (_) => c.setFilter(opt.$1),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1, color: ShodashaTheme.border),

          // Mobile Card Ledger (zero horizontal spreadsheet scrolling)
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
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      if (c.draftGuests.isNotEmpty || c.savedSales.isNotEmpty)
                        _buildGuestSection(c),
                      if (rows.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text(
                              'No matching customers',
                              style: TextStyle(color: ShodashaTheme.muted),
                            ),
                          ),
                        )
                      else
                        for (final row in rows)
                          _MobileCustomerJarCard(c: c, row: row),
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
                    kind: AppButtonKind.primary,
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
                    visualDensity: VisualDensity.compact,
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
}

class _MobileCustomerJarCard extends StatelessWidget {
  const _MobileCustomerJarCard({required this.c, required this.row});

  final DailySheetController c;
  final DailySheetCustomerRow row;

  @override
  Widget build(BuildContext context) {
    final highlighted = row.isDirty;
    final doneToday = row.todayDeliveredJars + row.todayExtraJars;
    final rateRs = row.containerPaise ~/ 100;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: highlighted ? const Color(0xFFF0F9FF) : ShodashaTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: highlighted
                ? ShodashaTheme.blue.withValues(alpha: 0.45)
                : ShodashaTheme.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              row.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: ShodashaTheme.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: row.isVendorCreated
                                  ? ShodashaTheme.amberTint
                                  : ShodashaTheme.blueTint,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              row.isVendorCreated ? 'Own' : 'Shodasha',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: row.isVendorCreated
                                    ? ShodashaTheme.warningDark
                                    : ShodashaTheme.blueDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${rateRs > 0 ? '₹$rateRs/jar · ' : ''}Held ${row.held}'
                        '${row.duesPaise > 0 ? ' · Due ₹${row.duesPaise ~/ 100}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: row.duesPaise > 0
                              ? ShodashaTheme.danger
                              : ShodashaTheme.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (doneToday > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.greenTint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Done $doneToday',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.successDark,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1, color: ShodashaTheme.border),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _LabeledJarStepper(
                    label: 'Regular',
                    value: row.draftDeliveryQty,
                    onDec: () => c.updateRow(row, (r) {
                      if (r.draftDeliveryQty > 0) r.draftDeliveryQty--;
                    }),
                    onInc: () => c.updateRow(row, (r) => r.draftDeliveryQty++),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _LabeledJarStepper(
                    label: 'Extra',
                    value: row.draftExtraQty,
                    onDec: () => c.updateRow(row, (r) {
                      if (r.draftExtraQty > 0) r.draftExtraQty--;
                    }),
                    onInc: () => c.updateRow(row, (r) => r.draftExtraQty++),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _LabeledJarStepper(
                    label: 'Empties',
                    value: row.draftEmpties,
                    onDec: () => c.updateRow(row, (r) {
                      if (r.draftEmpties > 0) r.draftEmpties--;
                    }),
                    onInc: () => c.updateRow(row, (r) => r.draftEmpties++),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    c.updateRow(
                      row,
                      (r) => r.draftPaymentMode =
                          r.draftPaymentMode == 'upi' ? 'cash' : 'upi',
                    );
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F7FA),
                      border: Border.all(color: ShodashaTheme.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      row.draftPaymentMode == 'upi' ? 'UPI' : 'Cash',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 4,
                  child: TextField(
                    controller: row.collectedCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => c.updateRow(row, (r) {}),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: ShodashaTheme.ink,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Cash ₹',
                      prefixText: '₹ ',
                      hintText: '0',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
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

class _LabeledJarStepper extends StatelessWidget {
  const _LabeledJarStepper({
    required this.label,
    required this.value,
    required this.onDec,
    required this.onInc,
  });

  final String label;
  final int value;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ShodashaTheme.border),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.muted,
            ),
          ),
          const Spacer(),
          InkWell(
            onTap: value > 0
                ? () {
                    HapticFeedback.selectionClick();
                    onDec();
                  }
                : null,
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 34,
              height: 40,
              child: Icon(
                Icons.remove_rounded,
                size: 17,
                color: value > 0 ? ShodashaTheme.ink : ShodashaTheme.muted,
              ),
            ),
          ),
          SizedBox(
            width: 22,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: value > 0 ? FontWeight.w700 : FontWeight.w500,
                color: value > 0 ? ShodashaTheme.blueDark : ShodashaTheme.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onInc();
            },
            borderRadius: BorderRadius.circular(8),
            child: const SizedBox(
              width: 34,
              height: 40,
              child: Icon(
                Icons.add_rounded,
                size: 17,
                color: ShodashaTheme.blueDark,
              ),
            ),
          ),
        ],
      ),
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
