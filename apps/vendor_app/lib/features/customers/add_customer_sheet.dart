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
  final _paidDays = TextEditingController(text: '0');

  bool _startSub = false;
  final String _schedule = 'daily';
  String _billingCycle = 'monthly';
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
    _paidDays.dispose();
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
        billingCycle: _billingCycle,
        initialPaidDays: (int.tryParse(_paidDays.text.trim()) ?? 0).clamp(
          0,
          365,
        ),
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
    return AppSheet(
      title: vtr('पुराना ग्राहक जोड़ें', 'Add customer'),
      onClose: () => Navigator.of(context).pop(false),
      footer: AppGradientButton(
        label: vtr('ग्राहक सेव करें', 'Save customer'),
        icon: Icons.check_rounded,
        tone: AppGlassTone.green,
        busy: _saving,
        enabled: !_saving,
        onTap: _submit,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              vtr(
                'रजिस्टर से ग्राहक, कस्टम रेट और पुराना हिसाब जोड़ें',
                'Add customer details, custom jar rate, and opening register balance.',
              ),
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: ShodashaTheme.muted,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: vtr('ग्राहक का नाम', 'Customer name'),
              ),
              validator: (v) =>
                  (v ?? '').trim().length < 2 ? 'Enter full name' : null,
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(10),
              ],
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: vtr(
                  '10 अंकों का मोबाइल नंबर',
                  '10-digit Indian mobile',
                ),
                prefixText: '+91 ',
              ),
              validator: (v) => validateIndianMobile(v ?? ''),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _address,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: vtr('पता', 'Address'),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _pincode,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(labelText: 'Pincode'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Text(
              vtr('कस्टम जार रेट (₹20 – ₹100)', 'Custom jar rate (₹20 – ₹100)'),
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _refill,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: '20L Refill (₹)',
                      prefixText: '₹ ',
                    ),
                    validator: (v) => _validateRate(v, 'Refill'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _container,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'With container (₹)',
                      prefixText: '₹ ',
                    ),
                    validator: (v) => _validateRate(v, 'Container'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Text(
              vtr('पुराना हिसाब (रजिस्टर से)', 'Opening register balance'),
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _held,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Empty jars held',
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _dues,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Old dues (₹)',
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        vtr(
                          'मंथली COD प्लान शुरू करें',
                          'Start monthly COD plan',
                        ),
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
                      const Text(
                'Auto-schedules morning orders with daily OTP',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                AppSwitch(
                  value: _startSub,
                  tone: AppGlassTone.blue,
                  semanticLabel: vtr(
                    'मंथली COD प्लान शुरू करें',
                    'Start monthly COD plan',
              ),
              onChanged: (v) => setState(() => _startSub = v),
            ),
              ],
            ),
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _startSub
                  ? Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                  vertical: AppSpacing.xs,
                                ),
                                decoration: BoxDecoration(
                                  color: ShodashaTheme.blueTint,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: ShodashaTheme.blue.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.today_rounded,
                                      size: 16,
                                      color: ShodashaTheme.blueDark,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Daily delivery',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: ShodashaTheme.blueDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                onPressed: _subQty > 1
                                    ? () => setState(() => _subQty--)
                                    : null,
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text(
                                '$_subQty',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          IconButton(
                            onPressed: _subQty < 10
                                ? () => setState(() => _subQty++)
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final entry in const [
                            ('daily', 'Daily'),
                            ('weekly', 'Weekly'),
                            ('15_days', '15 Days'),
                            ('monthly', 'Monthly'),
                          ])
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: ShodashaTheme.minTarget,
                                  ),
                                  child: ChoiceChip(
                              label: Text(entry.$2),
                              selected: _billingCycle == entry.$1,
                                    onSelected: (_) => setState(
                                      () => _billingCycle = entry.$1,
                                    ),
                                  ),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _paidDays,
                        keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                        decoration: const InputDecoration(
                          labelText: 'Days already paid (advance)',
                          suffixText: 'days',
                        ),
                      ),
                    ],
                  ),
                )
                  : const SizedBox.shrink(),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.dangerTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(
                    color: ShodashaTheme.danger.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: ShodashaTheme.danger,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
