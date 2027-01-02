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
  bool _saved = false;
  String? _saveError;
  _ServiceCheck _serviceState = _ServiceCheck.unchecked;

  final _houseFocus = FocusNode();
  final _streetFocus = FocusNode();
  final _pincodeFocus = FocusNode();
  final _draft = DraftDebouncer();
  static const _draftId = 'customer.address.new';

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
      final existingLabels = widget.controller.items
          .map((i) => i.label)
          .toSet();
      if (!existingLabels.contains('Home')) {
        _selectedTag = 'Home';
      } else if (!existingLabels.contains('Work')) {
        _selectedTag = 'Work';
      } else {
        _selectedTag = 'Other';
      }
      _customLabel = TextEditingController();
      _house.addListener(_saveDraftSoon);
      _street.addListener(_saveDraftSoon);
      _pincode.addListener(_saveDraftSoon);
      _landmark.addListener(_saveDraftSoon);
      _customLabel.addListener(_saveDraftSoon);
      _restoreDraft();
      unawaited(_prefillGpsIfPermitted());
    }
  }

  Future<void> _prefillGpsIfPermitted() async {
    if (!mounted || (_lat != 0 || _lng != 0)) return;
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.whileInUse &&
          perm != LocationPermission.always) {
        return;
      }
      final pos =
          await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 6),
            ),
          );
      if (!mounted || (_lat != 0 || _lng != 0)) return;
      if (pos.latitude != 0 || pos.longitude != 0) {
        setState(() {
          _lat = pos.latitude;
          _lng = pos.longitude;
          _hasPin = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    setState(() {
      if (_house.text.isEmpty && saved['house'] is String) {
        _house.text = saved['house'] as String;
      }
      if (_street.text.isEmpty && saved['street'] is String) {
        _street.text = saved['street'] as String;
      }
      if (_pincode.text.isEmpty && saved['pincode'] is String) {
        _pincode.text = saved['pincode'] as String;
      }
      if (_landmark.text.isEmpty && saved['landmark'] is String) {
        _landmark.text = saved['landmark'] as String;
      }
      if (_customLabel.text.isEmpty && saved['custom_label'] is String) {
        _customLabel.text = saved['custom_label'] as String;
      }
      if (saved['tag'] is String && (saved['tag'] as String).isNotEmpty) {
        _selectedTag = saved['tag'] as String;
      }
      if (saved['lift'] is bool) _lift = saved['lift'] as bool;
    });
    if (_pincode.text.trim().isNotEmpty) {
      unawaited(_checkPincodeService(_pincode.text));
    }
  }

  void _saveDraftSoon() {
    if (!_isNew) return;
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'house': _house.text,
          'street': _street.text,
          'pincode': _pincode.text,
          'landmark': _landmark.text,
          'custom_label': _customLabel.text,
          'tag': _selectedTag,
          'lift': _lift,
        }),
      );
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    if (_isNew) {
      _house.removeListener(_saveDraftSoon);
      _street.removeListener(_saveDraftSoon);
      _pincode.removeListener(_saveDraftSoon);
      _landmark.removeListener(_saveDraftSoon);
      _customLabel.removeListener(_saveDraftSoon);
    }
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

  late double _lat = widget.existing?.lat ?? 0;
  late double _lng = widget.existing?.lng ?? 0;
  bool _hasPin = false;

  Future<void> _pickPin() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final q = [
      _street.text.trim(),
      _pincode.text.trim(),
    ].where((s) => s.isNotEmpty).join(', ');
    final pt = await showPinPickerSheet(
      context,
      initial: (_lat != 0 || _lng != 0) ? LatLng(_lat, _lng) : null,
      initialSearchQuery: q.isNotEmpty ? q : null,
    );
    if (pt != null && mounted) {
      setState(() {
        _lat = pt.latitude;
        _lng = pt.longitude;
        _hasPin = true;
        _saveError = null;
      });
    }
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
    if (!_valid || _busy || _saved) return;

    setState(() => _busy = true);
    FocusManager.instance.primaryFocus?.unfocus();

    if (_lat == 0 && _lng == 0 && _street.text.trim().isNotEmpty) {
      try {
        final geo = await OsmGeocoder.geocodeBestEffort(
          address: _street.text.trim(),
          pincode: _pincode.text.trim(),
        ).timeout(const Duration(milliseconds: 1500));
        if (!mounted) return;
        if (geo != null) {
          _lat = geo.lat;
          _lng = geo.lng;
          _hasPin = true;
        }
      } catch (_) {
        // Offline / unmapped colony / test HTTP mock — save address without blocking.
      }
    }

    final house = _house.text.trim();
    final street = _street.text.trim();
    final fullAddress = '$house, $street';
    final landmark = _landmark.text.trim().isEmpty
        ? null
        : _landmark.text.trim();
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
      lat: _lat,
      lng: _lng,
    );

    final ok = await widget.controller.save(entry, isNew: _isNew);
    if (!mounted) return;

    if (ok) {
      if (_isNew) unawaited(FormDraftStore.clear(_draftId));
      setState(() {
        _busy = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (mounted) Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _saveError =
            widget.controller.errorMessage ?? addressStrings['server']!;
      });
    }
  }

  Widget _buildTagButton(String tag, IconData icon) {
    final selected = _selectedTag == tag;
    final accent = ShodashaTheme.blueAccentOf(context);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _selectedTag = tag);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? ShodashaTheme.softBlueTintOf(context)
                : ShodashaTheme.surfaceElevatedOf(context),
            border: Border.all(
              color: selected ? accent : ShodashaTheme.borderOf(context),
              width: selected ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? accent : ShodashaTheme.mutedOf(context),
              ),
              const SizedBox(width: 6),
              Text(
                tag,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? accent : ShodashaTheme.inkOf(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final border = ShodashaTheme.borderOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return PopScope(
      canPop: !_busy && !_saved,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Sheet Drag Handle
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                // Title Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isNew
                                ? addressStrings['addTitle']!
                                : addressStrings['editTitle']!,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Deliveries in India · Max 3 saved addresses',
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 22),
                      color: muted,
                      onPressed: (_busy || _saved)
                          ? null
                          : () => Navigator.of(context).pop(false),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Deliver To Tag Selector
                Text(
                  'Deliver to',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    _buildTagButton('Home', Icons.home_rounded),
                    const SizedBox(width: AppSpacing.sm),
                    _buildTagButton('Work', Icons.apartment_rounded),
                    const SizedBox(width: AppSpacing.sm),
                    _buildTagButton('Other', Icons.place_rounded),
                  ],
                ),

                if (_selectedTag == 'Other') ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: _customLabel,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(fontSize: 15),
                    decoration: InputDecoration(
                      labelText: 'Custom Label (e.g. Parents, Gym)',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          ShodashaTheme.radiusSm,
                        ),
                      ),
                    ),
                  ),
                ],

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
                    prefixIcon: const Icon(
                      Icons.door_front_door_outlined,
                      size: 20,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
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
                    prefixIcon: const Icon(
                      Icons.location_city_outlined,
                      size: 20,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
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
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: const TextStyle(fontSize: 15),
                        decoration: InputDecoration(
                          labelText: addressStrings['pincode'],
                          hintText: 'e.g. 462016',
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ShodashaTheme.radiusSm,
                            ),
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
                            horizontal: 12,
                            vertical: 14,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ShodashaTheme.radiusSm,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  label: (_lat != 0 || _lng != 0 || _hasPin)
                      ? 'Update map pin (${_lat.toStringAsFixed(4)}, ${_lng.toStringAsFixed(4)})'
                      : 'Pin location on map',
                  kind: AppButtonKind.secondary,
                  onPressed: _busy ? null : _pickPin,
                ),
                // Serviceability feedback
                AnimatedSize(
                  duration: Duration(
                    milliseconds: MediaQuery.disableAnimationsOf(context)
                        ? 0
                        : 180,
                  ),
                  curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                  alignment: Alignment.centerLeft,
                  child: switch (_serviceState) {
                    _ServiceCheck.checking => Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 4),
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
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _ServiceCheck.serviceable => Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 4),
                      child: Text(
                        addressStrings['serviceYes']!,
                        style: TextStyle(
                          fontSize: 12,
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _ServiceCheck.notServiceable => Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 4),
                      child: Text(
                        addressStrings['serviceNo']!,
                        style: TextStyle(
                          fontSize: 12,
                          color: dangerInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _ => const SizedBox.shrink(),
                  },
                ),

                const SizedBox(height: AppSpacing.sm),

                // Water Logistics: Lift Available Container
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.surfaceElevatedOf(context),
                    border: Border.all(color: border),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.softBlueTintOf(context),
                          borderRadius: BorderRadius.circular(
                            ShodashaTheme.radiusSm,
                          ),
                        ),
                        child: Icon(
                          Icons.elevator_outlined,
                          size: 20,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              addressStrings['lift']!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                            Text(
                              addressStrings['liftHelper']!,
                              style: TextStyle(
                                fontSize: 11,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch.adaptive(
                        value: _lift,
                        activeTrackColor: ShodashaTheme.blue,
                        onChanged: (v) => setState(() => _lift = v),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.sm),

                if (_saveError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _saveError!,
                      style: TextStyle(
                        color: dangerInk,
                        fontSize: 13,
                      ),
                    ),
                  ),

                const SizedBox(height: AppSpacing.lg),

                // Save CTA
                AppButton(
                  label: _isNew
                      ? addressStrings['save']!
                      : addressStrings['update']!,
                  kind: AppButtonKind.primary,
                  skyBlue: true,
                  height: 48,
                  busy: _busy,
                  success: _saved,
                  busyLabel: addressStrings['saving']!,
                  successLabel: _isNew ? 'Address saved' : 'Address updated',
                  onPressed: (_busy || _saved) ? null : _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
