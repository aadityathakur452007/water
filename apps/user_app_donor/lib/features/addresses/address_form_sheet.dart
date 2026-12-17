part of 'address_screen.dart';

class _AddressFormSheet extends StatefulWidget {
  const _AddressFormSheet({required this.controller, this.existing});

  final AddressController controller;
  final AddressEntry? existing;

  @override
  State<_AddressFormSheet> createState() => _AddressFormSheetState();
}

class _AddressFormSheetState extends State<_AddressFormSheet> {
  late final TextEditingController _house;
  late final TextEditingController _street;
  late final TextEditingController _pincode;
  late final TextEditingController _landmark;
  late final TextEditingController _customLabel;

  String _selectedTag = 'Home'; // 'Home', 'Work', 'Other'
  bool _lift = false;
  bool _touched = false;
  bool _busy = false;
  String? _saveError;
  _ServiceCheck _serviceState = _ServiceCheck.unchecked;

  final _houseFocus = FocusNode();
  final _streetFocus = FocusNode();
  final _pincodeFocus = FocusNode();

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _house = TextEditingController(text: e?.house ?? '');
    _street = TextEditingController(text: e?.street ?? e?.area ?? '');
    _pincode = TextEditingController(text: e?.pincode ?? '');
    _landmark = TextEditingController(text: e?.landmark ?? '');
    _lift = e?.lift ?? false;

    if (e != null) {
      final lbl = e.label.trim();
      if (lbl == 'Home') {
        _selectedTag = 'Home';
        _customLabel = TextEditingController();
      } else if (lbl == 'Work' || e.type == AddrType.office) {
        _selectedTag = 'Work';
        _customLabel = TextEditingController();
      } else {
        _selectedTag = 'Other';
        _customLabel = TextEditingController(text: lbl);
      }
      _serviceState = _ServiceCheck.unknown;
    } else {
      // Pick next available tag slot
      final existingLabels =
          widget.controller.items.map((i) => i.label).toSet();
      if (!existingLabels.contains('Home')) {
        _selectedTag = 'Home';
      } else if (!existingLabels.contains('Work')) {
        _selectedTag = 'Work';
      } else {
        _selectedTag = 'Other';
      }
      _customLabel = TextEditingController();
    }
  }

  @override
  void dispose() {
    _house.dispose();
    _street.dispose();
    _pincode.dispose();
    _landmark.dispose();
    _customLabel.dispose();
    _houseFocus.dispose();
    _streetFocus.dispose();
    _pincodeFocus.dispose();
    super.dispose();
  }

  bool get _houseOk => _house.text.trim().isNotEmpty;
  bool get _streetOk => _street.text.trim().isNotEmpty;
  bool get _pinOk => isValidPincode(_pincode.text);
  bool get _valid => _houseOk && _streetOk && _pinOk;

  int _serviceSeq = 0;

  Future<void> _checkPincodeService(String pin) async {
    final clean = pin.trim();
    final seq = ++_serviceSeq;
    if (!isValidPincode(clean)) {
      if (_serviceState != _ServiceCheck.unchecked) {
        setState(() => _serviceState = _ServiceCheck.unchecked);
      }
      return;
    }
    setState(() => _serviceState = _ServiceCheck.checking);
    final serviceable = await widget.controller.checkServiceable(clean);
    if (!mounted || seq != _serviceSeq) return;
    setState(() {
      _serviceState = serviceable == false
          ? _ServiceCheck.notServiceable
          : serviceable == true
              ? _ServiceCheck.serviceable
              : _ServiceCheck.unknown;
    });
  }

  Future<void> _save() async {
    setState(() {
      _touched = true;
      _saveError = null;
    });

    if (!_houseOk) {
      _houseFocus.requestFocus();
      return;
    }
    if (!_streetOk) {
      _streetFocus.requestFocus();
      return;
    }
    if (!_pinOk) {
      _pincodeFocus.requestFocus();
      return;
    }
    if (!_valid) return;

    setState(() => _busy = true);
    FocusManager.instance.primaryFocus?.unfocus();

    final house = _house.text.trim();
    final street = _street.text.trim();
    final fullAddress = '$house, $street';
    final landmark = _landmark.text.trim().isEmpty ? null : _landmark.text.trim();
    final pincode = _pincode.text.trim();

    String label = _selectedTag;
    if (_selectedTag == 'Other' && _customLabel.text.trim().isNotEmpty) {
      label = _customLabel.text.trim();
    }

    final entry = AddressEntry(
      id: widget.existing?.id ?? '',
      label: label,
      type: _selectedTag == 'Work' ? AddrType.office : AddrType.home,
      phone: widget.existing?.phone ?? '',
      pincode: pincode,
      addressLine: fullAddress,
      house: house,
      street: street,
      area: street,
      landmark: landmark,
      lift: _lift,
      isDefault: widget.existing?.isDefault ?? false,
      lat: widget.existing?.lat ?? 23.2599,
      lng: widget.existing?.lng ?? 77.4126,
    );

    final ok = await widget.controller.save(entry, isNew: _isNew);
    if (!mounted) return;
    setState(() => _busy = false);

    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saveError =
            widget.controller.errorMessage ?? addressStrings['server']!;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: AppSheet(
        title: _isNew
            ? addressStrings['addTitle']!
            : addressStrings['editTitle']!,
        onClose: _busy ? null : () => Navigator.of(context).pop(false),
        footer: AppButton(
          label: _isNew
              ? addressStrings['save']!
              : addressStrings['update']!,
          kind: AppButtonKind.primary,
          busy: _busy,
          onPressed: _busy ? null : _save,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Deliveries in India · Max 3 saved addresses',
              style: TextStyle(fontSize: 12, color: ShodashaTheme.muted),
            ),
            const SizedBox(height: AppSpacing.md),

            // Deliver To Tag Selector (Paper Ink chrome + vivid icon hues)
            const Text(
              'Deliver to',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            InkSegmentedBar<String>(
              options: const [
                InkSegmentOption(
                  value: 'Home',
                  label: 'Home',
                  icon: AppIcons.home,
                  iconColor: InkHues.blue,
                ),
                InkSegmentOption(
                  value: 'Work',
                  label: 'Work',
                  icon: AppIcons.work,
                  iconColor: InkHues.violet,
                ),
                InkSegmentOption(
                  value: 'Other',
                  label: 'Other',
                  icon: AppIcons.mapPin,
                  iconColor: InkHues.cyan,
                ),
              ],
              selected: _selectedTag,
              onSelected: (tag) => setState(() => _selectedTag = tag),
            ),

            AppReveal(
              visible: _selectedTag == 'Other',
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: TextField(
                  controller: _customLabel,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(fontSize: 15),
                  decoration: InputDecoration(
                    labelText: 'Custom Label (e.g. Parents, Gym)',
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(ShodashaTheme.radiusSm),
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: AppSpacing.md),

            // House / Flat No.
            TextField(
              controller: _house,
              focusNode: _houseFocus,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                labelText: addressStrings['house'],
                hintText: 'e.g. Flat 402, 4th Floor / House 12',
                prefixIcon: const AppIcon(
                  AppIcons.home,
                  size: 18,
                  color: InkHues.blue,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                errorText: _touched && !_houseOk
                    ? addressStrings['errHouse']
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),

            // Apartment / Street / Locality
            TextField(
              controller: _street,
              focusNode: _streetFocus,
              autocorrect: false,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                labelText: addressStrings['addressLine'],
                hintText: 'e.g. Royal Palms, Arera Colony',
                prefixIcon: const AppIcon(
                  AppIcons.building,
                  size: 18,
                  color: InkHues.cyan,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                errorText: _touched && !_streetOk
                    ? addressStrings['errLine']
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),

            // Pincode & Landmark Row
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: _pincode,
                    focusNode: _pincodeFocus,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(fontSize: 15),
                    decoration: InputDecoration(
                      labelText: addressStrings['pincode'],
                      hintText: 'e.g. 462016',
                      counterText: '',
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(ShodashaTheme.radiusSm),
                      ),
                      errorText: _touched && !_pinOk
                          ? addressStrings['errPincode']
                          : null,
                    ),
                    onChanged: (val) {
                      setState(() {});
                      _checkPincodeService(val);
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 6,
                  child: TextField(
                    controller: _landmark,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!_busy) _save();
                    },
                    style: const TextStyle(fontSize: 15),
                    decoration: InputDecoration(
                      labelText: addressStrings['landmark'],
                      hintText: 'e.g. Opp. Apollo Pharmacy',
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(ShodashaTheme.radiusSm),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // Serviceability feedback
            AnimatedSize(
              duration: AppMotion.responsive(context, AppMotion.reveal),
              curve: AppMotion.spring,
              alignment: Alignment.centerLeft,
              child: switch (_serviceState) {
                _ServiceCheck.checking => Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 4),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          addressStrings['serviceChecking']!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                _ServiceCheck.serviceable => Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 4),
                    child: Text(
                      addressStrings['serviceYes']!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.blue,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                _ServiceCheck.notServiceable => Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 4),
                    child: Text(
                      addressStrings['serviceNo']!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                _ => const SizedBox.shrink(),
              },
            ),

            const SizedBox(height: AppSpacing.sm),

            // Water Logistics: Lift Available Container
            InkSurface(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md, vertical: 10),
              child: Row(
                children: [
                  InkSurface(
                    padding: const EdgeInsets.all(6),
                    borderRadius: BorderRadius.circular(10),
                    child: const AppIcon(
                      AppIcons.building,
                      size: 18,
                      color: InkHues.cyan,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          addressStrings['lift']!,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                        Text(
                          addressStrings['liftHelper']!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppSwitch(
                    value: _lift,
                    semanticLabel: addressStrings['lift'],
                    onChanged: _busy ? null : (v) => setState(() => _lift = v),
                  ),
                ],
              ),
            ),

            AppReveal(
              visible: _saveError != null,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _saveError ?? '',
                  style: const TextStyle(
                    color: ShodashaTheme.danger,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
