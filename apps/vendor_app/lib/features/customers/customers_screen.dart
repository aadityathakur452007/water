// Customers screen: search + full partner directory + add old customer +
// per-customer custom rate management (₹20–₹100).

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/cascade.dart';

import 'package:shodasha_core/shodasha_core.dart' hide ApiException;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import '../../shared/ui/labeled_jar_stepper.dart';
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
    await showAddCustomerSheet(context, widget.controller);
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
      backgroundColor: ShodashaTheme.bgOf(context),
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
                  trailing: EmeraldBubbleIconButton(
                    icon: Icons.person_add_alt_1_outlined,
                    tooltip: vtr('ग्राहक जोड़ें', 'Add customer'),
                    onPressed: _openAddCustomer,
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
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final entry in [
                            (CustomerOriginFilter.all, 'All'),
                            (CustomerOriginFilter.vendorAdded, 'Vendor-added'),
                            (CustomerOriginFilter.appUsers, 'App users'),
                          ]) ...[
                            ChoiceChip(
                              label: Text(entry.$2),
                              selected: c.originFilter == entry.$1,
                              showCheckmark: false,
                              selectedColor: ShodashaTheme.blueTintOf(context),
                              backgroundColor: ShodashaTheme.surfaceOf(context),
                              side: BorderSide(
                                color: c.originFilter == entry.$1
                                    ? ShodashaTheme.blueAccentOf(context)
                                    : ShodashaTheme.borderOf(context),
                              ),
                              labelStyle: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: c.originFilter == entry.$1
                                    ? ShodashaTheme.blueAccentOf(context)
                                    : ShodashaTheme.inkSecondaryOf(context),
                              ),
                              onSelected: (_) => c.setOriginFilter(entry.$1),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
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
                LiquidGlassIcon(
                  icon: Icons.cloud_off_rounded,
                  size: 60,
                  iconSize: 28,
                  color: ShodashaTheme.mutedOf(context),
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
                  style: TextStyle(
                    fontSize: 13.5,
                    color: ShodashaTheme.mutedOf(context),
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
              style: TextStyle(color: ShodashaTheme.mutedOf(context)),
            ),
          );
        }
        return RefreshIndicator(
          color: ShodashaTheme.successInkOf(context),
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
                    final unitRupees = v.containerPaise ~/ 100;
                    final duesRupees = v.duesPaise ~/ 100;
                    final initial = v.name.trim().isNotEmpty
                        ? v.name.trim()[0].toUpperCase()
                        : 'C';
                    return CascadeItem(
                      index: i,
                      child: Material(
                        color: ShodashaTheme.surfaceOf(context),
                        shape: RoundedRectangleBorder(
                          side: BorderSide(
                            color: ShodashaTheme.borderOf(context),
                          ),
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
                                  decoration: BoxDecoration(
                                    color: ShodashaTheme.successTintOf(context),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    initial,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: ShodashaTheme.successInkOf(
                                        context,
                                      ),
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
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                                color: ShodashaTheme.inkOf(
                                                  context,
                                                ),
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
                                                  ? ShodashaTheme.successTintOf(
                                                      context,
                                                    )
                                                  : ShodashaTheme.bgOf(context),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              unitRupees > 0
                                                  ? '₹$unitRupees/jar'
                                                  : 'Rate pending',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                                color: v.hasCustomRate
                                                    ? ShodashaTheme.successInkOf(
                                                        context,
                                                      )
                                                    : ShodashaTheme.mutedOf(
                                                        context,
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (v.phone != null &&
                                          v.phone!.isNotEmpty)
                                        Text(
                                          v.phone!,
                                          style: TextStyle(
                                            color: ShodashaTheme.mutedOf(
                                              context,
                                            ),
                                            fontSize: 12.5,
                                            fontFeatures: const [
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
                                            style: TextStyle(
                                              color: ShodashaTheme.mutedOf(
                                                context,
                                              ),
                                              fontSize: 12,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          if (duesRupees > 0)
                                            Text(
                                              '₹$duesRupees due',
                                              style: TextStyle(
                                                color: ShodashaTheme
                                                    .warningInkOf(context),
                                                fontWeight: FontWeight.w600,
                                                fontSize: 12,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          if (v.pendingDuesPickup != null)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color:
                                                    ShodashaTheme.warningTintOf(
                                                      context,
                                                    ),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                'Pay req ₹${v.pendingDuesPickup!.requestedAmountPaise ~/ 100}',
                                                style: TextStyle(
                                                  color:
                                                      ShodashaTheme.warningInkOf(
                                                        context,
                                                      ),
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 11,
                                                  fontFeatures: const [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          if (v.total > 0)
                                            Text(
                                              '${v.done}/${v.total} today',
                                              style: TextStyle(
                                                color: ShodashaTheme.mutedOf(
                                                  context,
                                                ),
                                                fontSize: 12,
                                                fontFeatures: const [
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
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: ShodashaTheme.mutedOf(context),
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

class _EditCustomerSheet extends StatefulWidget {
  const _EditCustomerSheet({
    required this.customer,
    required this.controller,
  });

  final VendorCustomer customer;
  final CustomersController controller;

  @override
  State<_EditCustomerSheet> createState() => _EditCustomerSheetState();
}

class _EditCustomerSheetState extends State<_EditCustomerSheet> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.customer.name,
  );
  late final TextEditingController _phoneCtrl = TextEditingController(
    text: widget.customer.phone ?? '',
  );
  late final TextEditingController _addressCtrl = TextEditingController(
    text: widget.customer.address,
  );
  late final TextEditingController _pincodeCtrl = TextEditingController(
    text: widget.customer.pincode,
  );
  bool _saving = false;
  bool _saved = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _pincodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || _saved) return;
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a valid customer name.');
      return;
    }
    final pin = _pincodeCtrl.text.trim();
    if (pin.isNotEmpty &&
        (pin.length != 6 || int.tryParse(pin) == null || pin.startsWith('0'))) {
      setState(() => _error = 'Enter a valid 6-digit Indian pincode.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.editCustomer(
        customerId: widget.customer.id,
        name: name,
        phone: widget.customer.isVendorCreated ? _phoneCtrl.text.trim() : null,
        address: _addressCtrl.text.trim(),
        pincode: pin,
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message.isNotEmpty ? e.message : 'Could not save changes.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save changes.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEditPhone = widget.customer.isVendorCreated;
    return AppSheet(
      title: 'Edit customer',
      onClose: () => Navigator.of(context).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            keyboardType: TextInputType.name,
            autofillHints: const [AutofillHints.name],
            autocorrect: false,
            maxLength: 50,
            decoration: const InputDecoration(
              labelText: 'Customer name',
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _phoneCtrl,
            enabled: canEditPhone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Mobile number',
              helperText: canEditPhone
                  ? null
                  : 'App customer number cannot be edited by vendor',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _addressCtrl,
            keyboardType: TextInputType.streetAddress,
            autofillHints: const [AutofillHints.fullStreetAddress],
            textInputAction: TextInputAction.next,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Delivery address',
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _pincodeCtrl,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 6,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'Pincode',
              counterText: '',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              style: TextStyle(
                color: ShodashaTheme.dangerInkOf(context),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Save changes',
            kind: AppButtonKind.primary,
            busy: _saving,
            success: _saved,
            busyLabel: 'Saving…',
            successLabel: 'Saved',
            onPressed: (_saving || _saved) ? null : _submit,
          ),
        ],
      ),
    );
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
  late final TextEditingController _containerCtrl;
  late final TextEditingController _limitCtrl;
  bool _saving = false;
  bool _rateSaved = false;
  bool _savingLimit = false;
  bool _limitSaved = false;
  bool _isOffice = false;
  bool _savingOffice = false;
  String? _rateError;
  String? _limitError;
  String? _deleteError;

  @override
  void initState() {
    super.initState();
    _containerCtrl = TextEditingController(
      text: '${widget.customer.containerPaise ~/ 100}',
    );
    _limitCtrl = TextEditingController(text: '${widget.customer.dailyLimit}');
    _isOffice = widget.customer.isOffice;
  }

  @override
  void dispose() {
    _containerCtrl.dispose();
    _limitCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveRate() async {
    if (_saving || _rateSaved) return;
    final container = int.tryParse(_containerCtrl.text.trim());
    if (container == null || container < 20 || container > 100) {
      setState(() => _rateError = 'Rate must be between ₹20 and ₹100');
      return;
    }
    setState(() {
      _saving = true;
      _rateError = null;
    });
    try {
      await widget.controller.updateRate(
        customerId: widget.customer.id,
        containerPaise: container * 100,
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _rateSaved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _rateError = friendlyErrorText(e, fallback: 'Could not update rate');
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
    if (_savingLimit || _limitSaved) return;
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
      setState(() {
        _savingLimit = false;
        _limitSaved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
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

  Future<void> _toggleOffice(bool next) async {
    if (_savingOffice) return;
    final prev = _isOffice;
    setState(() {
      _isOffice = next;
      _savingOffice = true;
      _limitError = null;
    });
    try {
      await widget.controller.setOfficeFlag(
        customerId: widget.customer.id,
        isOffice: next,
      );
      if (!mounted) return;
      setState(() => _savingOffice = false);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isOffice = prev;
        _savingOffice = false;
        _limitError = e.message.isNotEmpty
            ? e.message
            : 'Could not update office tag';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isOffice = prev;
        _savingOffice = false;
        _limitError = 'Could not update office tag';
      });
    }
  }

  Future<void> _openEditCustomer() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final updated = await showAppSheet<bool>(
      context: context,
      builder: (_) => _EditCustomerSheet(
        customer: widget.customer,
        controller: widget.controller,
      ),
    );
    if (updated == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _resetCustomerPassword() async {
    final c = widget.customer;
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Reset password?',
      message:
          'Generate a 24-hour temporary password for ${c.name}? This will sign them out on all devices.',
      confirmLabel: 'Generate temp password',
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await widget.controller.api.issueCustomerTempPassword(c.id);
      final tempPw = (res['temp_password'] ?? '').toString();
      if (!mounted || tempPw.isEmpty) return;
      await showAppSheet<void>(
        context: context,
        builder: (sheetCtx) => AppSheet(
          title: 'Temporary password',
          onClose: () => Navigator.of(sheetCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Share this one-time password with ${c.name}. It expires in 24 hours and requires setting a new password on sign-in.',
                style: TextStyle(
                  fontSize: 13,
                  color: ShodashaTheme.mutedOf(sheetCtx),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(sheetCtx),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(
                    color: ShodashaTheme.blueAccentOf(
                      sheetCtx,
                    ).withValues(alpha: 0.25),
                  ),
                ),
                child: SelectableText(
                  tempPw,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                    color: ShodashaTheme.inkOf(sheetCtx),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              AppButton(
                label: 'Copy password',
                kind: AppButtonKind.primary,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: tempPw));
                  showAppToast(
                    sheetCtx,
                    'Copied temporary password',
                    tone: AppToastTone.success,
                  );
                },
              ),
            ],
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        e.message.isNotEmpty ? e.message : 'Could not reset password',
        tone: AppToastTone.error,
      );
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        'Could not reset password',
        tone: AppToastTone.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    final addrLine = [
      if (c.address.trim().isNotEmpty) c.address.trim(),
      if (c.pincode.trim().isNotEmpty) c.pincode.trim(),
    ].join(' · ');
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
                    style: TextStyle(
                      color: ShodashaTheme.mutedOf(context),
                      fontSize: 14,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _CustomerOriginBadge(customer: c),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
          ] else ...[
            Align(
              alignment: Alignment.centerLeft,
              child: _CustomerOriginBadge(customer: c),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (addrLine.isNotEmpty) ...[
            Text(
              addrLine,
              style: TextStyle(
                color: ShodashaTheme.mutedOf(context),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              AppButton(
                label: 'Edit details',
                kind: AppButtonKind.secondary,
                expand: false,
                onPressed: _openEditCustomer,
              ),
              AppButton(
                label: 'Reset password',
                kind: AppButtonKind.secondary,
                expand: false,
                onPressed: _resetCustomerPassword,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(
                color: ShodashaTheme.blueAccentOf(
                  context,
                ).withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Empty jars held',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${c.held}',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Outstanding dues',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.mutedOf(context),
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
                            ? ShodashaTheme.warningInkOf(context)
                            : ShodashaTheme.blueAccentOf(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          if (c.pendingDuesPickup != null && c.duesPaise > 0) ...[
            _VendorDuesPickupCard(
              customer: c,
              pickup: c.pendingDuesPickup!,
              onConfirmCollected: () async {
                await widget.controller.collectCustomerDues(
                  c.id,
                  amountPaise: c.pendingDuesPickup!.requestedAmountPaise,
                );
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
            const SizedBox(height: AppSpacing.xl),
          ],
          if (widget.customer.isVendorCreated) ...[
            Text(
              'Custom jar rate (₹20 – ₹100)',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _containerCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(
                labelText: '20L Water Container rate (₹)',
                prefixText: '₹ ',
              ),
            ),
            if (_rateError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _rateError!,
                style: TextStyle(
                  color: ShodashaTheme.dangerInkOf(context),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            AppGradientButton(
              label: 'Save rate',
              icon: Icons.check_rounded,
              busy: _saving,
              success: _rateSaved,
              busyLabel: 'Saving…',
              successLabel: 'Rate saved',
              enabled: !_saving && !_rateSaved,
              onTap: _saveRate,
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ShodashaTheme.blueTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 18,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Shodasha price · ₹${widget.customer.containerPaise ~/ 100}/jar · Managed by Admin',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.blueAccentOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _isOffice,
            activeTrackColor: ShodashaTheme.blueAccentOf(context),
            title: Text(
              'Office account',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
            subtitle: Text(
              'Allows bulk plans above 10 jars & monthly dues without ₹2,000 COD cap',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
            onChanged: _savingOffice ? null : _toggleOffice,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Daily jar limit (1 – 100)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                flex: 3,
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
              const SizedBox(width: AppSpacing.md),
              Expanded(
                flex: 2,
                child: AppButton(
                  label: 'Update',
                  kind: AppButtonKind.secondary,
                  busy: _savingLimit,
                  success: _limitSaved,
                  busyLabel: 'Updating…',
                  successLabel: 'Updated',
                  onPressed: (_savingLimit || _limitSaved) ? null : _saveLimit,
                ),
              ),
            ],
          ),
          if (_limitError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _limitError!,
              style: TextStyle(
                color: ShodashaTheme.dangerInkOf(context),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (c.stops.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            Text(
              "Today's stops",
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.inkOf(context),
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
                  color: ShodashaTheme.bgOf(context),
                  border: Border.all(color: ShodashaTheme.borderOf(context)),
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
                      style: TextStyle(
                        color: ShodashaTheme.mutedOf(context),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Monthly subscription plan',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(context),
              border: Border.all(color: ShodashaTheme.borderOf(context)),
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
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.inkOf(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.subscriptionStatus == null
                            ? 'Tap Set plan to schedule recurring jars'
                            : '${c.subscriptionSchedule} · 20L Water Container',
                        style: TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.mutedOf(context),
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
                  kind: AppButtonKind.primary,
                  icon: Icons.calendar_month_outlined,
                  expand: false,
                  onPressed: () => _openSubscriptionSheet(context, c),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          Text(
            'Daily delivery & cash',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            c.advancePaise > 0
                ? 'Advance credit ${rupees(c.advancePaise)}'
                : c.paidDaysRemaining > 0
                ? 'Paid through ${c.paidDaysRemaining} more days'
                : (c.isOfflineCustomer
                      ? 'Offline customer (No OTP)'
                      : 'App customer'),
            style: TextStyle(
              fontSize: 12.5,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: "Mark Today's Jar",
                  kind: AppButtonKind.primary,
                  icon: Icons.local_shipping_outlined,
                  onPressed: () => _openMarkDailySheet(context, c),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppButton(
                  label: 'Record cash',
                  kind: AppButtonKind.money,
                  icon: Icons.payments_outlined,
                  onPressed: () => _openRecordCashSheet(context, c),
                ),
              ),
            ],
          ),
          if (_deleteError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _deleteError!,
              style: TextStyle(
                color: ShodashaTheme.dangerInkOf(context),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (c.isVendorCreated)
            AppButton(
              label: 'Delete customer',
              kind: AppButtonKind.danger,
              onPressed: () => _confirmDeleteCustomer(context, c),
            )
          else
            Text(
              'Shodasha app customers are managed by Admin (history preserved).',
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.mutedOf(context),
              ),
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
    final cashCtrl = TextEditingController(text: '${c.containerPaise ~/ 100}');
    String? sheetError;
    var busy = false;
    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final maxPaise = fulls * c.containerPaise + c.duesPaise;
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
                      color: ShodashaTheme.blueTintOf(sCtx),
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
                    ),
                    child: Text(
                      "App customer has a pending stop today — complete it with their delivery OTP in Today's Route.",
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.blueAccentOf(sCtx),
                      ),
                    ),
                  ),
                ],
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: delivered,
                  title: const Text(
                    'Jar delivered today?',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  onChanged: (v) => setS(() {
                    delivered = v;
                    sheetError = null;
                  }),
                ),
                if (delivered) ...[
                  LabeledJarStepper(
                    label: 'Full jars delivered',
                    value: fulls,
                    minValue: 1,
                    onDec: () => setS(() {
                      fulls--;
                      cashCtrl.text = '${(fulls * c.containerPaise) ~/ 100}';
                      sheetError = null;
                    }),
                    onInc: () => setS(() {
                      fulls++;
                      cashCtrl.text = '${(fulls * c.containerPaise) ~/ 100}';
                      sheetError = null;
                    }),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  LabeledJarStepper(
                    label: 'Empty jars returned',
                    value: empties,
                    onDec: () => setS(() => empties--),
                    onInc: () => setS(() => empties++),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: paidToday,
                    title: const Text(
                      'Customer paid today?',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      paidToday
                          ? 'Cash collected today'
                          : 'Add to customer dues (Udhaar)',
                    ),
                    onChanged: (v) => setS(() {
                      paidToday = v;
                      sheetError = null;
                    }),
                  ),
                  if (paidToday)
                    TextField(
                      controller: cashCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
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
                    style: TextStyle(
                      color: ShodashaTheme.dangerInkOf(sCtx),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppGradientButton(
                  label: 'Save delivery',
                  busy: busy,
                  busyLabel: 'Saving…',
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
    );
    // No dispose: the sheet future completes while the exit animation still
    // rebuilds the field. This per-open controller is left to GC instead.
  }

  Future<void> _openSubscriptionSheet(
    BuildContext ctx,
    VendorCustomer c,
  ) async {
    final maxSubQty = c.isOffice ? c.dailyLimit.clamp(1, 100) : 20;
    var status = c.subscriptionStatus == 'paused' ? 'paused' : 'active';
    var qty = c.subscriptionQty.clamp(1, maxSubQty);
    var schedule = c.subscriptionSchedule == 'alternate'
        ? 'alternate'
        : 'daily';
    final billingCycle = c.billingCycle;
    final billingMode = c.billingMode;
    String? sheetError;
    var busy = false;

    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => StatefulBuilder(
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
                    onPressed: qty < maxSubQty ? () => setS(() => qty++) : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'daily', label: Text('Daily')),
                  ButtonSegment(value: 'alternate', label: Text('Alternate')),
                ],
                selected: {schedule},
                onSelectionChanged: (v) => setS(() => schedule = v.first),
              ),
              const SizedBox(height: AppSpacing.md),
              const Text(
                '20L Water Container',
                style: TextStyle(fontWeight: FontWeight.w500),
              ),
              if (sheetError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sheetError!,
                  style: TextStyle(
                    color: ShodashaTheme.dangerInkOf(sCtx),
                    fontSize: 12.5,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Save subscription',
                kind: AppButtonKind.primary,
                busy: busy,
                busyLabel: 'Saving…',
                onPressed: busy
                    ? null
                    : () async {
                        if (status == 'canceled') {
                          final confirmed = await showConfirmSheet(
                            context: sCtx,
                            title: 'Cancel subscription?',
                            message: 'Stop recurring deliveries for ${c.name}?',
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
                          await widget.controller.upsertSubscription(
                            customerId: c.id,
                            status: status,
                            qty: qty,
                            scheduleType: schedule,
                            skuMix: 'container',
                            billingCycle: billingCycle,
                            billingMode: billingMode,
                            paidDays: 0,
                          );
                          if (mounted) {
                            if (sCtx.mounted) Navigator.of(sCtx).pop();
                            Navigator.of(context).pop();
                          }
                        } on ApiException catch (e) {
                          if (sCtx.mounted) {
                            setS(() {
                              busy = false;
                              sheetError = friendlyErrorText(e);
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
    );
  }

  Future<void> _openRecordCashSheet(BuildContext ctx, VendorCustomer c) async {
    final cashCtrl = TextEditingController(
      text: c.duesPaise > 0 ? '${c.duesPaise ~/ 100}' : '',
    );
    String? sheetError;
    var busy = false;
    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final cashRs = int.tryParse(cashCtrl.text.trim()) ?? 0;
          return AppSheet(
            title: 'Record cash received',
            onClose: () => Navigator.of(sCtx).pop(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  c.duesPaise > 0
                      ? 'Pending dues ${rupees(c.duesPaise)} · excess becomes advance credit'
                      : 'No pending dues — the full amount becomes advance credit',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ShodashaTheme.mutedOf(sCtx),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: cashCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setS(() => sheetError = null),
                  decoration: const InputDecoration(
                    labelText: 'Cash received (₹)',
                    prefixText: '₹ ',
                  ),
                ),
                if (sheetError != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    sheetError!,
                    style: TextStyle(
                      color: ShodashaTheme.dangerInkOf(sCtx),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                AppGradientButton(
                  label: 'Save cash',
                  busy: busy,
                  busyLabel: 'Saving…',
                  enabled: !busy,
                  onTap: () async {
                    if (busy) return;
                    setS(() {
                      busy = true;
                      sheetError = null;
                    });
                    try {
                      await widget.controller.recordPaymentDays(
                        customerId: c.id,
                        cashPaise: cashRs * 100,
                      );
                      if (mounted) {
                        if (sCtx.mounted) Navigator.of(sCtx).pop();
                        Navigator.of(context).pop();
                      }
                    } on ApiException catch (e) {
                      if (sCtx.mounted) {
                        setS(() {
                          busy = false;
                          sheetError = friendlyErrorText(e);
                        });
                      }
                    } catch (_) {
                      if (sCtx.mounted) {
                        setS(() {
                          busy = false;
                          sheetError = 'Could not save cash';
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
          Navigator.of(context).pop();
          showAppToast(
            context,
            'Collected ₹$duesRs & deleted ${c.name}',
            tone: AppToastTone.success,
          );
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
        Navigator.of(context).pop();
        showAppToast(context, 'Customer deleted', tone: AppToastTone.success);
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
    final isDark = ShodashaTheme.isDark(context);
    final (label, bg, fg, border) = customer.isVendorCreated
        ? (customer.isOfflineCustomer
              ? (
                  'Offline · Added by you',
                  ShodashaTheme.warningTintOf(context),
                  ShodashaTheme.warningInkOf(context),
                  isDark
                      ? const Color(0x66FACC15)
                      : ShodashaTheme.solarBorder,
                )
              : (
                  'Vendor-added · App',
                  ShodashaTheme.blueTintOf(context),
                  ShodashaTheme.blueAccentOf(context),
                  isDark
                      ? ShodashaTheme.blueAccentDark.withValues(alpha: 0.35)
                      : ShodashaTheme.skyWash,
                ))
        : (
            'App user',
            ShodashaTheme.bgOf(context),
            ShodashaTheme.mutedOf(context),
            ShodashaTheme.borderOf(context),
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

class _VendorDuesPickupCard extends StatefulWidget {
  const _VendorDuesPickupCard({
    required this.customer,
    required this.pickup,
    required this.onConfirmCollected,
  });

  final VendorCustomer customer;
  final VendorDuesPickup pickup;
  final Future<void> Function() onConfirmCollected;

  @override
  State<_VendorDuesPickupCard> createState() => _VendorDuesPickupCardState();
}

class _VendorDuesPickupCardState extends State<_VendorDuesPickupCard> {
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirmCollected();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyErrorText(e);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not clear dues. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final duesRs = widget.customer.duesPaise ~/ 100;
    final reqRs = widget.pickup.requestedAmountPaise ~/ 100;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.warningTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        border: Border.all(
          color: ShodashaTheme.warningInkOf(context).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.notifications_active_outlined,
                size: 18,
                color: ShodashaTheme.warningInkOf(context),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cash dues pickup request: ₹$reqRs (of ₹$duesRs total dues)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.warningInkOf(context),
                  ),
                ),
              ),
            ],
          ),
          if (widget.pickup.note.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.pickup.note,
              style: TextStyle(
                fontSize: 12,
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.dangerInkOf(context),
              ),
            ),
          ],
          const SizedBox(height: 10),
          AppButton(
            label: 'Confirm ₹$reqRs Cash Received & Clear Dues',
            kind: AppButtonKind.money,
            busy: _busy,
            busyLabel: 'Clearing dues…',
            onPressed: _busy ? null : _submit,
          ),
        ],
      ),
    );
  }
}
