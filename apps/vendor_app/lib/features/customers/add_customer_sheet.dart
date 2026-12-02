part of 'customers_screen.dart';

class _AddCustomerSheet extends StatefulWidget {
  const _AddCustomerSheet({required this.controller});

  final CustomersController controller;

  @override
  State<_AddCustomerSheet> createState() => _AddCustomerSheetState();
}

class _AddCustomerSheetState extends State<_AddCustomerSheet> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _pincode = TextEditingController(text: '462001');
  final _refill = TextEditingController(text: '28');
  final _container = TextEditingController(text: '30');
  final _held = TextEditingController(text: '0');
  final _dues = TextEditingController(text: '0');

  bool _startSub = false;
  String _schedule = 'daily';
  int _subQty = 1;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _pincode.dispose();
    _refill.dispose();
    _container.dispose();
    _held.dispose();
    _dues.dispose();
    super.dispose();
  }

  String? _validateRate(String? raw, String label) {
    final v = int.tryParse((raw ?? '').trim());
    if (v == null || v < 20 || v > 100) {
      return '$label must be ₹20–₹100';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false) || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final refillRupees = int.parse(_refill.text.trim());
      final containerRupees = int.parse(_container.text.trim());
      final heldCount = int.tryParse(_held.text.trim()) ?? 0;
      final duesRupees = int.tryParse(_dues.text.trim()) ?? 0;
      await widget.controller.addCustomer(
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        address: _address.text.trim(),
        pincode: _pincode.text.trim(),
        refillPaise: refillRupees * 100,
        containerPaise: containerRupees * 100,
        openingHeld: heldCount.clamp(0, 50),
        openingDuesPaise: (duesRupees * 100).clamp(0, 500000),
        startSubscription: _startSub,
        scheduleType: _schedule,
        subQty: _subQty,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message.isNotEmpty ? e.message : 'Could not save customer';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save customer — please retry';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg + bottom),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ShodashaTheme.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  vtr('पुराना ग्राहक जोड़ें', 'Add customer'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  vtr(
                    'रजिस्टर से ग्राहक, कस्टम रेट और पुराना हिसाब जोड़ें',
                    'Add customer details, custom jar rate, and opening register balance',
                  ),
                  style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: vtr('ग्राहक का नाम', 'Customer name')),
                  validator: (v) => (v ?? '').trim().length < 2 ? 'Enter full name' : null,
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  decoration: InputDecoration(
                    labelText: vtr('10 अंकों का मोबाइल नंबर', '10-digit Indian mobile'),
                    prefixText: '+91 ',
                  ),
                  validator: (v) => validateIndianMobile(v ?? ''),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _address,
                        decoration: InputDecoration(labelText: vtr('पता', 'Address')),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _pincode,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration: const InputDecoration(labelText: 'Pincode'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  vtr('कस्टम जार रेट (₹20 – ₹100)', 'Custom jar rate (₹20 – ₹100)'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _refill,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: '20L Refill (₹)',
                          prefixText: '₹ ',
                        ),
                        validator: (v) => _validateRate(v, 'Refill'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _container,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Jar + Container (₹)',
                          prefixText: '₹ ',
                        ),
                        validator: (v) => _validateRate(v, 'Container'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  vtr('पुराना हिसाब (रजिस्टर से)', 'Opening register balance'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _held,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(labelText: 'Empty jars held'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _dues,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Old dues (₹)',
                          prefixText: '₹ ',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _startSub,
                  activeTrackColor: ShodashaTheme.teal,
                  title: Text(
                    vtr('मंथली COD प्लान शुरू करें', 'Start Monthly COD plan'),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Auto-schedules morning orders with daily OTP',
                    style: TextStyle(fontSize: 12, color: ShodashaTheme.muted),
                  ),
                  onChanged: (v) => setState(() => _startSub = v),
                ),
                if (_startSub) ...[
                  Row(
                    children: [
                      ChoiceChip(
                        label: const Text('Daily'),
                        selected: _schedule == 'daily',
                        selectedColor: ShodashaTheme.blueTint,
                        onSelected: (_) => setState(() => _schedule = 'daily'),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Alternate days'),
                        selected: _schedule == 'alternate',
                        selectedColor: ShodashaTheme.blueTint,
                        onSelected: (_) => setState(() => _schedule = 'alternate'),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: _subQty > 1 ? () => setState(() => _subQty--) : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text('$_subQty', style: const TextStyle(fontWeight: FontWeight.w700)),
                      IconButton(
                        onPressed: _subQty < 10 ? () => setState(() => _subQty++) : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    _error!,
                    style: const TextStyle(
                      color: ShodashaTheme.danger,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: vtr('ग्राहक सेव करें', 'Save customer'),
                  kind: AppButtonKind.primary,
                  busy: _saving,
                  onPressed: _saving ? null : _submit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
