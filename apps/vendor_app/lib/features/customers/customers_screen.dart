// Customers screen: search + full partner directory + add old customer +
// per-customer custom rate management (₹20–₹100).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/cascade.dart';
import '../../core/phone_validator.dart';
import '../../core/theme.dart';
import '../../core/vendor_locale.dart';
import '../../shared/ui/app_button.dart';
import 'customers_controller.dart';

part 'add_customer_sheet.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key, required this.controller});

  final CustomersController controller;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _search = TextEditingController();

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
    super.dispose();
  }

  Future<void> _openAddCustomer() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(ShodashaTheme.radiusSheet)),
      ),
      builder: (_) => _AddCustomerSheet(controller: widget.controller),
    );
    if (added == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(vtr('ग्राहक जुड़ गया', 'Customer added'))),
      );
    }
  }

  void _openDetail(VendorCustomer c) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(ShodashaTheme.radiusSheet)),
      ),
      builder: (_) => _CustomerDetailSheet(
        customer: c,
        controller: widget.controller,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(vtr('ग्राहक', 'Customers')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: TextButton.icon(
              onPressed: _openAddCustomer,
              style: TextButton.styleFrom(foregroundColor: ShodashaTheme.tealDeep),
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
              label: Text(
                vtr('जोड़ें', 'Add'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
            child: TextField(
              controller: _search,
              onChanged: c.setQuery,
              decoration: InputDecoration(
                labelText: vtr('नाम या फ़ोन से खोजें', 'Search name or phone'),
                prefixIcon: const Icon(Icons.search, size: 20),
              ),
            ),
          ),
          Expanded(child: _body(c)),
        ],
      ),
    );
  }

  Widget _body(CustomersController c) {
    switch (c.state) {
      case CustomersState.loading:
        return ListView.separated(
          padding: const EdgeInsets.all(AppSpacing.lg),
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
          itemBuilder: (_, _) => Container(
            height: 80,
            decoration: BoxDecoration(
              color: ShodashaTheme.surface,
              border: Border.all(color: ShodashaTheme.border),
              borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            ),
          ),
        );
      case CustomersState.offline:
      case CustomersState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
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
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  vtr('अभी कोई ग्राहक नहीं है', 'No customers yet'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  vtr(
                    'रजिस्टर के पुराने ग्राहक और उनके जार रेट यहाँ जोड़ें',
                    'Add your existing register customers and custom jar rates here',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: ShodashaTheme.muted),
                ),
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: vtr('ग्राहक जोड़ें', 'Add customer'),
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: _openAddCustomer,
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
          onRefresh: c.load,
          child: CascadeScope(
            itemCount: items.length,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 96),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
              itemBuilder: (context, i) {
                final v = items[i];
                final refillRupees = v.refillPaise ~/ 100;
                final duesRupees = v.duesPaise ~/ 100;
                final initial = v.name.trim().isNotEmpty ? v.name.trim()[0].toUpperCase() : 'C';
                return CascadeItem(
                  index: i,
                  child: InkWell(
                    onTap: () => _openDetail(v),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: ShodashaTheme.surface,
                        border: Border.all(color: ShodashaTheme.border),
                        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: ShodashaTheme.minTarget,
                            height: ShodashaTheme.minTarget,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: ShodashaTheme.bg,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              initial,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: ShodashaTheme.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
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
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: v.hasCustomRate ? ShodashaTheme.blueTint : ShodashaTheme.bg,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '₹$refillRupees/jar',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: v.hasCustomRate ? ShodashaTheme.tealDeep : ShodashaTheme.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (v.phone != null && v.phone!.isNotEmpty)
                                  Text(
                                    v.phone!,
                                    style: const TextStyle(color: ShodashaTheme.muted, fontSize: 12),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 10,
                                  children: [
                                    Text(
                                      '${v.held} jars held',
                                      style: const TextStyle(color: ShodashaTheme.muted, fontSize: 12),
                                    ),
                                    if (duesRupees > 0)
                                      Text(
                                        '₹$duesRupees due',
                                        style: const TextStyle(
                                          color: ShodashaTheme.warning,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    if (v.total > 0)
                                      Text(
                                        '${v.done}/${v.total} today',
                                        style: const TextStyle(color: ShodashaTheme.muted, fontSize: 12),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right, color: ShodashaTheme.muted),
                        ],
                      ),
                    ),
                  ),
                );
              },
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
  String? _error;

  @override
  void initState() {
    super.initState();
    _refillCtrl = TextEditingController(text: '${widget.customer.refillPaise ~/ 100}');
    _containerCtrl = TextEditingController(text: '${widget.customer.containerPaise ~/ 100}');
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
    if (refill == null || refill < 20 || refill > 100 || container == null || container < 20 || container > 100) {
      setState(() => _error = 'Rates must be between ₹20 and ₹100');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.updateRate(
        customerId: widget.customer.id,
        refillPaise: refill * 100,
        containerPaise: container * 100,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated rate for ${widget.customer.name}')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message.isNotEmpty ? e.message : 'Could not update rate';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not update rate';
      });
    }
  }

  Future<void> _saveLimit() async {
    final limit = int.tryParse(_limitCtrl.text.trim());
    if (limit == null || limit < 1 || limit > 100) {
      setState(() => _error = 'Daily limit must be between 1 and 100 jars');
      return;
    }
    setState(() {
      _savingLimit = true;
      _error = null;
    });
    try {
      await widget.controller.updateDailyLimit(
        customerId: widget.customer.id,
        dailyLimit: limit,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Daily jar limit set to $limit for ${widget.customer.name}',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _savingLimit = false;
        _error = e.message.isNotEmpty ? e.message : 'Could not update limit';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _savingLimit = false;
        _error = 'Could not update limit';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg + bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.name,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18, color: ShodashaTheme.ink),
              ),
              if (c.phone != null && c.phone!.isNotEmpty)
                Text(c.phone!, style: const TextStyle(color: ShodashaTheme.muted, fontSize: 13)),
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.bg,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  border: Border.all(color: ShodashaTheme.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Jars held: ${c.held}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    Text(
                      'Dues: ₹${c.duesPaise ~/ 100}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.duesPaise > 0 ? ShodashaTheme.warning : ShodashaTheme.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              const Text(
                'Custom jar rate (₹20 – ₹100)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ShodashaTheme.ink),
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _refillCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: '20L Refill (₹)', prefixText: '₹ '),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextField(
                      controller: _containerCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: 'Container (₹)', prefixText: '₹ '),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(_error!, style: const TextStyle(color: ShodashaTheme.danger, fontSize: 12)),
              ],
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: 'Save rate',
                kind: AppButtonKind.primary,
                busy: _saving,
                onPressed: _saving ? null : _saveRate,
              ),
              const SizedBox(height: AppSpacing.md),
              const Text(
                'Daily jar limit (1 – 100)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ShodashaTheme.ink),
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _limitCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Max jars / day',
                        suffixText: 'jars',
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(
                    width: 120,
                    child: ElevatedButton(
                      onPressed: _savingLimit ? null : _saveLimit,
                      child: _savingLimit
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Save limit'),
                    ),
                  ),
                ],
              ),
              if (c.stops.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                const Text(
                  "Today's stops",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ShodashaTheme.ink),
                ),
                const SizedBox(height: AppSpacing.xs),
                for (final s in c.stops)
                  Container(
                    margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      border: Border.all(color: ShodashaTheme.border),
                      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('Stop ${s.seq}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        Text(s.status, style: const TextStyle(color: ShodashaTheme.muted, fontSize: 12)),
                      ],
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
