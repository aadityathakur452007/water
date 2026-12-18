// Customers screen: search + full partner directory + add old customer +
// per-customer custom rate management (₹20–₹100).

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/cascade.dart';

import 'package:shodasha_core/shodasha_core.dart' hide ApiException;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import '../daily_sheet/daily_sheet_controller.dart';
import '../daily_sheet/daily_sheet_screen.dart';
import 'customers_controller.dart';

part 'add_customer_sheet.dart';

/// Opens the Add Customer bottom sheet from any screen (e.g. Home or Customers).
Future<bool?> showAddCustomerSheet(
  BuildContext context,
  CustomersController controller,
) {
  return showAppSheet<bool>(
    context: context,
    builder: (_) => _AddCustomerSheet(controller: controller),
  );
}

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key, required this.controller});

  final CustomersController controller;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _search = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    if (widget.controller.state == CustomersState.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.controller.load();
      });
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _search.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _openAddCustomer() async {
    final added = await showAddCustomerSheet(context, widget.controller);
    if (added == true && mounted) {
      showAppToast(
        context,
        vtr('ग्राहक जुड़ गया', 'Customer added'),
        tone: AppToastTone.success,
      );
    }
  }

  void _openDailySheet() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DailySheetScreen(
          controller: DailySheetController(api: widget.controller.api),
          onCommitted: () => widget.controller.load(),
        ),
      ),
    );
  }

  void _openDetail(VendorCustomer c) {
    showAppSheet<void>(
      context: context,
      builder: (_) =>
          _CustomerDetailSheet(customer: c, controller: widget.controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 220),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: vtr('ग्राहक', 'Customers'),
                  showBack: false,
                  trailing: BubbleIconGroup(
                    actions: [
                      BubbleIconAction(
                        icon: Icons.table_chart_outlined,
                        tooltip: 'Daily Sheet',
                        color: InkHues.cyan,
                        onPressed: _openDailySheet,
                      ),
                      BubbleIconAction(
                        icon: Icons.person_add_alt_1_outlined,
                        tooltip: vtr('ग्राहक जोड़ें', 'Add customer'),
                        color: InkHues.green,
                        onPressed: _openAddCustomer,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                  child: TextField(
                    controller: _search,
                    autocorrect: false,
                    onChanged: c.setQuery,
                    decoration: InputDecoration(
                      labelText: vtr(
                        'नाम या फ़ोन से खोजें',
                        'Search name or phone',
                      ),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    ),
                  ),
                ),
                if (c.state == CustomersState.loaded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: InkSegmentedBar<CustomerOriginFilter>(
                      selected: c.originFilter,
                      onSelected: c.setOriginFilter,
                      options: const [
                        InkSegmentOption(
                          value: CustomerOriginFilter.all,
                          label: 'All',
                        ),
                        InkSegmentOption(
                          value: CustomerOriginFilter.vendorAdded,
                          label: 'Vendor-added',
                        ),
                        InkSegmentOption(
                          value: CustomerOriginFilter.appUsers,
                          label: 'App users',
                              ),
                          ],
                    ),
                  ),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(CustomersController c) {
    switch (c.state) {
      case CustomersState.loading:
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, _) => const ShimmerSkeleton(height: 84),
        );
      case CustomersState.offline:
      case CustomersState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LiquidGlassIcon(
                  icon: Icons.cloud_off_rounded,
                  size: 60,
                  iconSize: 28,
                  color: ShodashaTheme.muted,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.error ?? vtr('लोड नहीं हुआ', 'Could not load customers'),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: vtr('फिर से कोशिश करें', 'Retry'),
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: c.load,
                ),
              ],
            ),
          ),
        );
      case CustomersState.empty:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LiquidGlassIcon(
                  icon: Icons.people_outline_rounded,
                  size: 60,
                  iconSize: 28,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  vtr('अभी कोई ग्राहक नहीं है', 'No customers yet'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  vtr(
                    'रजिस्टर के पुराने ग्राहक और उनके जार रेट यहाँ जोड़ें',
                    'Add your existing register customers and custom jar rates here',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: ShodashaTheme.muted,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppGradientButton(
                  label: vtr('ग्राहक जोड़ें', 'Add customer'),
                  icon: Icons.person_add_alt_1_outlined,
                  onTap: _openAddCustomer,
                ),
              ],
            ),
          ),
        );
      case CustomersState.loaded:
        final items = c.items;
        if (items.isEmpty) {
          return Center(
            child: Text(
              vtr('खोज में कोई ग्राहक नहीं मिला', 'No matching customers'),
              style: const TextStyle(color: ShodashaTheme.muted),
            ),
          );
        }
        return RefreshIndicator(
          color: ShodashaTheme.blue,
          onRefresh: c.load,
          child: PrimaryScrollController(
            controller: _scrollCtrl,
            child: Scrollbar(
              controller: _scrollCtrl,
              child: CascadeScope(
                itemCount: items.length,
                child: ListView.separated(
                  controller: _scrollCtrl,
                  padding: EdgeInsets.fromLTRB(
                    24,
                    4,
                    24,
                    BottomPadding.of(context, minimum: 116),
                  ),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final v = items[i];
                    final refillRupees = v.refillPaise ~/ 100;
                    final duesRupees = v.duesPaise ~/ 100;
                    final initial = v.name.trim().isNotEmpty
                        ? v.name.trim()[0].toUpperCase()
                        : 'C';
                    return CascadeItem(
                      index: i,
                      child: Material(
                        color: ShodashaTheme.surface,
                        shape: RoundedRectangleBorder(
                          side: const BorderSide(color: ShodashaTheme.border),
                          borderRadius: BorderRadius.circular(
                            ShodashaTheme.radius,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _openDetail(v),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  alignment: Alignment.center,
                                  decoration: const BoxDecoration(
                                    color: ShodashaTheme.blueTint,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    initial,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: ShodashaTheme.blueDark,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              v.name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                                color: ShodashaTheme.ink,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: v.hasCustomRate
                                                  ? ShodashaTheme.blueTint
                                                  : ShodashaTheme.bg,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              '₹$refillRupees/jar',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                                color: v.hasCustomRate
                                                    ? ShodashaTheme.blueDark
                                                    : ShodashaTheme.muted,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (v.phone != null &&
                                          v.phone!.isNotEmpty)
                                        Text(
                                          v.phone!,
                                          style: const TextStyle(
                                            color: ShodashaTheme.muted,
                                            fontSize: 12.5,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          _CustomerOriginBadge(customer: v),
                                          Text(
                                            '${v.held} jars held',
                                            style: const TextStyle(
                                              color: ShodashaTheme.muted,
                                              fontSize: 12,
                                              fontFeatures: [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          if (duesRupees > 0)
                                            Text(
                                              '₹$duesRupees due',
                                              style: const TextStyle(
                                                color: ShodashaTheme.warning,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 12,
                                                fontFeatures: [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          if (v.total > 0)
                                            Text(
                                              '${v.done}/${v.total} today',
                                              style: const TextStyle(
                                                color: ShodashaTheme.muted,
                                                fontSize: 12,
                                                fontFeatures: [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: ShodashaTheme.muted,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
    }
  }
}

class _CustomerDetailSheet extends StatefulWidget {
  const _CustomerDetailSheet({
    required this.customer,
    required this.controller,
  });

  final VendorCustomer customer;
  final CustomersController controller;

  @override
  State<_CustomerDetailSheet> createState() => _CustomerDetailSheetState();
}

class _CustomerDetailSheetState extends State<_CustomerDetailSheet> {
  late final TextEditingController _refillCtrl;
  late final TextEditingController _containerCtrl;
  late final TextEditingController _limitCtrl;
  bool _saving = false;
  bool _savingLimit = false;
  String? _rateError;
  String? _limitError;
  String? _deleteError;

  @override
  void initState() {
    super.initState();
    _refillCtrl = TextEditingController(
      text: '${widget.customer.refillPaise ~/ 100}',
    );
    _containerCtrl = TextEditingController(
      text: '${widget.customer.containerPaise ~/ 100}',
    );
    _limitCtrl = TextEditingController(text: '${widget.customer.dailyLimit}');
  }

  @override
  void dispose() {
    _refillCtrl.dispose();
    _containerCtrl.dispose();
    _limitCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveRate() async {
    final refill = int.tryParse(_refillCtrl.text.trim());
    final container = int.tryParse(_containerCtrl.text.trim());
    if (refill == null ||
        refill < 20 ||
        refill > 100 ||
        container == null ||
        container < 20 ||
        container > 100) {
      setState(() => _rateError = 'Rates must be between ₹20 and ₹100');
      return;
    }
    setState(() {
      _saving = true;
      _rateError = null;
    });
    try {
      await widget.controller.updateRate(
        customerId: widget.customer.id,
        refillPaise: refill * 100,
        containerPaise: container * 100,
      );
      if (!mounted) return;
      showAppToast(
        context,
        'Updated rate for ${widget.customer.name}',
        tone: AppToastTone.success,
      );
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _rateError = e.message.isNotEmpty ? e.message : 'Could not update rate';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _rateError = 'Could not update rate';
      });
    }
  }

  Future<void> _saveLimit() async {
    final limit = int.tryParse(_limitCtrl.text.trim());
    if (limit == null || limit < 1 || limit > 100) {
      setState(
        () => _limitError = 'Daily limit must be between 1 and 100 jars',
      );
      return;
    }
    setState(() {
      _savingLimit = true;
      _limitError = null;
    });
    try {
      await widget.controller.updateDailyLimit(
        customerId: widget.customer.id,
        dailyLimit: limit,
      );
      if (!mounted) return;
      showAppToast(
        context,
        'Daily jar limit set to $limit for ${widget.customer.name}',
        tone: AppToastTone.success,
      );
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _savingLimit = false;
        _limitError = e.message.isNotEmpty
            ? e.message
            : 'Could not update limit';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _savingLimit = false;
        _limitError = 'Could not update limit';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    return AppSheet(
      title: c.name,
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.phone != null && c.phone!.isNotEmpty) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    c.phone!,
                    style: const TextStyle(
                      color: ShodashaTheme.muted,
                      fontSize: 14,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _CustomerOriginBadge(customer: c),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ] else ...[
            Align(
              alignment: Alignment.centerLeft,
              child: _CustomerOriginBadge(customer: c),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTint,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(
                color: ShodashaTheme.blue.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Empty jars held',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${c.held}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Outstanding dues',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '₹${c.duesPaise ~/ 100}',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: c.duesPaise > 0
                            ? ShodashaTheme.warning
                            : ShodashaTheme.blue,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          const Text(
            'Custom jar rates (₹20 – ₹100)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _refillCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    labelText: '20L Refill (₹)',
                    prefixText: '₹ ',
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: _containerCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    labelText: 'With container (₹)',
                    prefixText: '₹ ',
                  ),
                ),
              ),
            ],
          ),
          if (_rateError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _rateError!,
              style: const TextStyle(
                color: ShodashaTheme.danger,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          AppGradientButton(
            label: 'Save rates',
            icon: Icons.check_rounded,
            busy: _saving,
            enabled: !_saving,
            onTap: _saveRate,
          ),
          const SizedBox(height: AppSpacing.xl),
          const Text(
            'Daily jar limit (1 – 100)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 190,
                child: TextField(
                  controller: _limitCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Max jars per day',
                    suffixText: 'jars',
                  ),
                ),
              ),
              SizedBox(
                width: 140,
                child: AppButton(
                  label: 'Update',
                  kind: AppButtonKind.secondary,
                  busy: _savingLimit,
                  onPressed: _savingLimit ? null : _saveLimit,
                ),
              ),
            ],
          ),
          if (_limitError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _limitError!,
              style: const TextStyle(
                color: ShodashaTheme.danger,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (c.stops.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            const Text(
              "Today's stops",
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final s in c.stops)
              Container(
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: ShodashaTheme.bg,
                  border: Border.all(color: ShodashaTheme.border),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Stop ${s.seq}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      s.status,
                      style: const TextStyle(
                        color: ShodashaTheme.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.xl),
          const Text(
            'Monthly subscription plan',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF5F7FA),
              border: Border.all(color: ShodashaTheme.border),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.subscriptionStatus == null
                            ? 'No recurring plan'
                            : '${c.subscriptionStatus![0].toUpperCase()}${c.subscriptionStatus!.substring(1)} · ${c.subscriptionQty} × ${c.subscriptionSkuMix}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.ink,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.subscriptionStatus == null
                            ? 'Tap Set plan to schedule recurring jars'
                            : '${c.subscriptionSchedule} · ${c.billingCycle} · ${c.billingMode}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                AppButton(
                  label: c.subscriptionStatus == null
                      ? 'Set plan'
                      : 'Edit plan',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  onPressed: () => _openSubscriptionSheet(context, c),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          const Text(
            'Daily delivery & payment cycle',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            c.paidDaysRemaining > 0
                ? 'Cycle: ${c.billingCycle} · Paid for ${c.paidDaysRemaining} more days'
                : 'Cycle: ${c.billingCycle} · ${c.isOfflineCustomer ? "Offline customer (No OTP)" : "App customer"}',
            style: const TextStyle(fontSize: 12.5, color: ShodashaTheme.muted),
          ),
          const SizedBox(height: AppSpacing.sm),
          LayoutBuilder(
            builder: (context, constraints) {
              final markJar = AppButton(
                  label: "Mark Today's Jar",
                  kind: AppButtonKind.secondary,
                  onPressed: () => _openMarkDailySheet(context, c),
              );
              final markDays = AppButton(
                  label: 'Mark Days Paid',
                  kind: AppButtonKind.secondary,
                  onPressed: () => _openPaymentDaysSheet(context, c),
              );
              if (constraints.maxWidth < 360) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    markJar,
                    const SizedBox(height: AppSpacing.sm),
                    markDays,
            ],
                );
              }
              return Row(
                children: [
                  Expanded(child: markJar),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: markDays),
                ],
              );
            },
          ),
          if (_deleteError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _deleteError!,
              style: const TextStyle(
                color: ShodashaTheme.danger,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          AppButton(
            label: 'Delete customer',
            kind: AppButtonKind.danger,
            onPressed: () => _confirmDeleteCustomer(context, c),
          ),
        ],
      ),
    );
  }

  Future<void> _openMarkDailySheet(BuildContext ctx, VendorCustomer c) async {
    final hasPendingStop = c.stops.any((s) => s.status == 'pending');
    var delivered = true;
    var fulls = 1;
    var empties = 0;
    var paidToday = true;
    final cashCtrl = TextEditingController(text: '${c.refillPaise ~/ 100}');
    String? sheetError;
    var busy = false;
    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => AppSheetDisposeScope(
        onDispose: cashCtrl.dispose,
        child: StatefulBuilder(
        builder: (sCtx, setS) {
          final maxPaise = fulls * c.refillPaise + c.duesPaise;
          final cashRs = int.tryParse(cashCtrl.text.trim()) ?? 0;
          final overCap = delivered && paidToday && (cashRs * 100) > maxPaise;
          return AppSheet(
          title: "Mark today's delivery",
          onClose: () => Navigator.of(sCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!c.isOfflineCustomer && hasPendingStop) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.blueTint,
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  ),
                  child: const Text(
                    'App customer has a pending stop today — complete it with their delivery OTP in Today’s Route.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blueDark,
                    ),
                  ),
                ),
              ],
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Jar delivered today?',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      AppSwitch(
                value: delivered,
                        semanticLabel: 'Jar delivered today?',
                onChanged: (v) => setS(() {
                  delivered = v;
                  sheetError = null;
                }),
              ),
                    ],
                  ),
              if (delivered) ...[
                Row(
                  children: [
                        const Expanded(
                          child: Text(
                            'Full jars delivered',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: fulls > 1
                          ? () => setS(() {
                                fulls--;
                                  cashCtrl.text =
                                      '${(fulls * c.refillPaise) ~/ 100}';
                                sheetError = null;
                              })
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                        Text(
                          '$fulls',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: () => setS(() {
                        fulls++;
                        cashCtrl.text = '${(fulls * c.refillPaise) ~/ 100}';
                        sheetError = null;
                      }),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                Row(
                  children: [
                        const Expanded(
                          child: Text(
                            'Empty jars returned',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                          onPressed: empties > 0
                              ? () => setS(() => empties--)
                              : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                        Text(
                          '$empties',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: () => setS(() => empties++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Customer paid today?',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                paidToday
                                    ? 'Cash collected today'
                                    : 'Add to customer dues (Udhaar)',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AppSwitch(
                  value: paidToday,
                          semanticLabel: 'Customer paid today?',
                  onChanged: (v) => setS(() {
                    paidToday = v;
                    sheetError = null;
                  }),
                ),
                      ],
                    ),
                if (paidToday)
                  TextField(
                    controller: cashCtrl,
                    keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                    onChanged: (_) => setS(() => sheetError = null),
                    decoration: InputDecoration(
                      labelText: 'Cash collected (₹)',
                      prefixText: '₹ ',
                      helperText: 'Max ₹${maxPaise ~/ 100} (today + dues)',
                          errorText: overCap
                              ? 'Cannot exceed ₹${maxPaise ~/ 100}'
                              : null,
                    ),
                  ),
              ],
              if (sheetError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sheetError!,
                      style: const TextStyle(
                        color: ShodashaTheme.danger,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              AppGradientButton(
                label: 'Save delivery',
                busy: busy,
                enabled: !busy && !overCap,
                onTap: () async {
                  if (overCap) return;
                  setS(() {
                    busy = true;
                    sheetError = null;
                  });
                  try {
                    await widget.controller.markDailyDelivery(
                      customerId: c.id,
                      delivered: delivered,
                      fullsGiven: fulls,
                      emptiesReturned: empties,
                      paidToday: paidToday,
                      cashPaise: paidToday ? cashRs * 100 : 0,
                    );
                    if (mounted) {
                      // Toast first: the root overlay entry survives both pops,
                      // whereas this sheet's context is deactivated once popped.
                          showAppToast(
                            context,
                            'Daily delivery saved',
                            tone: AppToastTone.success,
                          );
                      if (sCtx.mounted) Navigator.of(sCtx).pop();
                      Navigator.of(context).pop();
                    }
                  } on ApiException catch (e) {
                    if (sCtx.mounted) {
                      setS(() {
                        busy = false;
                        sheetError = e.message;
                      });
                    }
                  } catch (_) {
                    if (sCtx.mounted) {
                      setS(() {
                        busy = false;
                        sheetError = 'Could not save delivery';
                      });
                    }
                  }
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

  Future<void> _openSubscriptionSheet(
    BuildContext ctx,
    VendorCustomer c,
  ) async {
    var status = c.subscriptionStatus == 'paused' ? 'paused' : 'active';
    var qty = c.subscriptionQty.clamp(1, 20);
    var schedule = c.subscriptionSchedule;
    var skuMix = c.subscriptionSkuMix;
    var billingCycle = c.billingCycle;
    var billingMode = c.billingMode;
    final paidDaysCtrl = TextEditingController(text: '0');
    String? sheetError;
    var busy = false;

    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => AppSheetDisposeScope(
        onDispose: paidDaysCtrl.dispose,
        child: StatefulBuilder(
        builder: (sCtx, setS) => AppSheet(
          title: 'Monthly subscription plan',
          onClose: () => Navigator.of(sCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: [
                  const ButtonSegment(value: 'active', label: Text('Active')),
                  const ButtonSegment(value: 'paused', label: Text('Paused')),
                  if (c.subscriptionId != null)
                      const ButtonSegment(
                        value: 'canceled',
                        label: Text('Cancel'),
                      ),
                ],
                selected: {status},
                onSelectionChanged: (v) => setS(() {
                  status = v.first;
                  sheetError = null;
                }),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Jars per delivery',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: qty > 1 ? () => setS(() => qty--) : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text(
                    '$qty',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: qty < 20 ? () => setS(() => qty++) : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'daily', label: Text('Daily')),
                  ButtonSegment(value: 'alternate', label: Text('Alternate')),
                  ButtonSegment(value: 'weekly', label: Text('Weekly')),
                ],
                selected: {schedule},
                onSelectionChanged: (v) => setS(() => schedule = v.first),
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'refill', label: Text('20L Refill')),
                    ButtonSegment(
                      value: 'container',
                      label: Text('With Container'),
                    ),
                ],
                selected: {skuMix},
                onSelectionChanged: (v) => setS(() => skuMix = v.first),
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'monthly', label: Text('Monthly')),
                  ButtonSegment(value: '15_days', label: Text('15 Days')),
                  ButtonSegment(value: 'weekly', label: Text('Weekly')),
                ],
                selected: {
                    const [
                          'monthly',
                          '15_days',
                          'weekly',
                        ].contains(billingCycle)
                      ? billingCycle
                      : 'monthly',
                },
                onSelectionChanged: (v) => setS(() => billingCycle = v.first),
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<String>(
                segments: const [
                    ButtonSegment(
                      value: 'monthly_postpaid',
                      label: Text('Postpaid'),
                    ),
                    ButtonSegment(
                      value: 'monthly_prepaid',
                      label: Text('Prepaid'),
                    ),
                    ButtonSegment(
                      value: 'per_delivery',
                      label: Text('Per Drop'),
                    ),
                ],
                selected: {billingMode},
                onSelectionChanged: (v) => setS(() => billingMode = v.first),
              ),
              if (status == 'active') ...[
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: paidDaysCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Advance paid days (optional)',
                    helperText: '0 keeps existing paid-through date',
                  ),
                ),
              ],
              if (sheetError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sheetError!,
                  style: const TextStyle(
                    color: ShodashaTheme.danger,
                    fontSize: 12.5,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Save subscription',
                kind: AppButtonKind.primary,
                busy: busy,
                onPressed: busy
                    ? null
                    : () async {
                        if (status == 'canceled') {
                          final confirmed = await showConfirmSheet(
                            context: sCtx,
                            title: 'Cancel subscription?',
                            message:
                                'Stop recurring deliveries for ${c.name}?',
                            confirmLabel: 'Yes, cancel plan',
                            cancelLabel: 'Keep plan',
                            destructive: true,
                          );
                          if (confirmed != true || !sCtx.mounted) return;
                        }
                        setS(() {
                          busy = true;
                          sheetError = null;
                        });
                        try {
                            final pd =
                                (int.tryParse(paidDaysCtrl.text.trim()) ?? 0)
                              .clamp(0, 365);
                          await widget.controller.upsertSubscription(
                            customerId: c.id,
                            status: status,
                            qty: qty,
                            scheduleType: schedule,
                            skuMix: skuMix,
                            billingCycle: billingCycle,
                            billingMode: billingMode,
                            paidDays: pd,
                          );
                          if (mounted) {
                            // Toast first: root overlay survives both pops.
                            showAppToast(
                              context,
                              'Subscription updated for ${c.name}',
                              tone: AppToastTone.success,
                            );
                            if (sCtx.mounted) Navigator.of(sCtx).pop();
                            Navigator.of(context).pop();
                          }
                        } on ApiException catch (e) {
                          if (sCtx.mounted) {
                            setS(() {
                              busy = false;
                              sheetError = e.message;
                            });
                          }
                        } catch (_) {
                          if (sCtx.mounted) {
                            setS(() {
                              busy = false;
                              sheetError = 'Could not update subscription';
                            });
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Future<void> _openPaymentDaysSheet(BuildContext ctx, VendorCustomer c) async {
    var cycle = c.billingCycle;
    final unitPaise = c.dailyRatePaise > 0 ? c.dailyRatePaise : c.refillPaise;
    final daysCtrl = TextEditingController(text: '7');
    final cashCtrl = TextEditingController(text: '${(7 * unitPaise) ~/ 100}');
    var settleDues = true;
    String? sheetError;
    var busy = false;
    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => AppSheetDisposeScope(
        onDispose: () {
          daysCtrl.dispose();
          cashCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (sCtx, setS) {
          final daysPaid = int.tryParse(daysCtrl.text.trim()) ?? 0;
            final maxPaise =
                daysPaid * unitPaise + (settleDues ? c.duesPaise : 0);
          final cashRs = int.tryParse(cashCtrl.text.trim()) ?? 0;
          final overCap = (cashRs * 100) > maxPaise;
          return AppSheet(
          title: 'Payment cycle & days paid',
          onClose: () => Navigator.of(sCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                  InkSegmentedBar<String>(
                    selected: cycle,
                    onSelected: (v) => setS(() => cycle = v),
                    options: const [
                      InkSegmentOption(value: 'daily', label: 'Daily'),
                      InkSegmentOption(value: 'weekly', label: 'Weekly'),
                      InkSegmentOption(value: '15_days', label: '15 Days'),
                      InkSegmentOption(value: 'monthly', label: 'Monthly'),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: daysCtrl,
                      keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                      onChanged: (v) {
                        final d = int.tryParse(v.trim()) ?? 0;
                        setS(() {
                              cashCtrl.text =
                                  '${(d * unitPaise + (settleDues ? c.duesPaise : 0)) ~/ 100}';
                          sheetError = null;
                        });
                      },
                          decoration: const InputDecoration(
                            labelText: 'Days paid',
                          ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: TextField(
                      controller: cashCtrl,
                      keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                      onChanged: (_) => setS(() => sheetError = null),
                      decoration: InputDecoration(
                        labelText: 'Cash received (₹)',
                        prefixText: '₹ ',
                        helperText: 'Max ₹${maxPaise ~/ 100}',
                            errorText: overCap
                                ? 'Max ₹${maxPaise ~/ 100}'
                                : null,
                      ),
                    ),
                  ),
                ],
              ),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Also clear pending dues?',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      AppSwitch(
                value: settleDues,
                        semanticLabel: 'Also clear pending dues?',
                onChanged: (v) => setS(() {
                  settleDues = v;
                  sheetError = null;
                }),
              ),
                    ],
                  ),
              if (sheetError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sheetError!,
                      style: const TextStyle(
                        color: ShodashaTheme.danger,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              AppGradientButton(
                label: 'Save payment',
                busy: busy,
                enabled: !busy && !overCap,
                onTap: () async {
                  if (overCap) return;
                  setS(() {
                    busy = true;
                    sheetError = null;
                  });
                  try {
                    await widget.controller.recordPaymentDays(
                      customerId: c.id,
                      daysPaid: daysPaid,
                      cashPaise: cashRs * 100,
                      billingCycle: cycle,
                      settleDues: settleDues,
                    );
                    if (mounted) {
                      // Toast first: the root overlay entry survives both pops.
                          showAppToast(
                            context,
                            'Payment days updated',
                            tone: AppToastTone.success,
                          );
                      if (sCtx.mounted) Navigator.of(sCtx).pop();
                      Navigator.of(context).pop();
                    }
                  } on ApiException catch (e) {
                    if (sCtx.mounted) {
                      setS(() {
                        busy = false;
                        sheetError = e.message;
                      });
                    }
                  } catch (_) {
                    if (sCtx.mounted) {
                      setS(() {
                        busy = false;
                        sheetError = 'Could not save payment';
                      });
                    }
                  }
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

  Future<void> _confirmDeleteCustomer(
    BuildContext ctx,
    VendorCustomer c,
  ) async {
    if (c.duesPaise > 0) {
      final duesRs = c.duesPaise ~/ 100;
      final ok = await showConfirmSheet(
        context: ctx,
        title: 'Collect ₹$duesRs dues first',
        message:
            '${c.name} has ₹$duesRs pending dues. Collect cash now before deleting?',
        confirmLabel: 'Collect ₹$duesRs & Delete',
        destructive: true,
      );
      if (ok != true || !mounted) return;
      try {
        await widget.controller.collectCustomerDues(c.id);
        await widget.controller.deleteCustomer(c.id);
        if (mounted) {
          showAppToast(
            context,
            'Collected ₹$duesRs & deleted ${c.name}',
            tone: AppToastTone.success,
          );
          Navigator.of(context).pop();
        }
      } catch (e) {
        if (mounted) {
          setState(() => _deleteError = 'Could not delete customer');
        }
      }
      return;
    }

    final ok = await showConfirmSheet(
      context: ctx,
      title: 'Delete ${c.name}?',
      message: 'This removes the customer from your active list while preserving past records.',
      confirmLabel: 'Delete customer',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await widget.controller.deleteCustomer(c.id);
      if (mounted) {
        showAppToast(context, 'Customer deleted', tone: AppToastTone.success);
        Navigator.of(context).pop();
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _deleteError = e.message);
    }
  }
}

class _CustomerOriginBadge extends StatelessWidget {
  const _CustomerOriginBadge({required this.customer});

  final VendorCustomer customer;

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg, border) = customer.isVendorCreated
        ? (customer.isOfflineCustomer
            ? (
                'Offline · Added by you',
                ShodashaTheme.amberTint,
                ShodashaTheme.warningDark,
                ShodashaTheme.solarBorder,
              )
            : (
                'Vendor-added · App',
                ShodashaTheme.blueTint,
                ShodashaTheme.blueDark,
                ShodashaTheme.skyWash,
              ))
        : (
            'App user',
            ShodashaTheme.bg,
            ShodashaTheme.muted,
            ShodashaTheme.border,
          );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
