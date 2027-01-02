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
  late final TextEditingController _container = TextEditingController(
    text: widget.controller.defaultContainerPaise != null
        ? '${widget.controller.defaultContainerPaise! ~/ 100}'
        : '',
  );
  final _held = TextEditingController(text: '0');
  final _dues = TextEditingController(text: '0');
  final _draft = DraftDebouncer();
  static const _draftId = 'vendor.add_customer';

  bool _startSub = false;
  bool _isOffice = false;
  String _schedule = 'daily';
  int _subQty = 1;
  bool _saving = false;
  bool _saved = false;
  bool _detectingPin = false;
  double? _lat;
  double? _lng;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _phone, _address, _pincode, _container, _held, _dues]) {
      c.addListener(_saveDraftSoon);
    }
    _restoreDraft();
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    setState(() {
      if (_name.text.isEmpty && saved['name'] is String) {
        _name.text = saved['name'] as String;
      }
      if (_phone.text.isEmpty && saved['phone'] is String) {
        _phone.text = saved['phone'] as String;
      }
      if (_address.text.isEmpty && saved['address'] is String) {
        _address.text = saved['address'] as String;
      }
      if (saved['pincode'] is String && (saved['pincode'] as String).isNotEmpty) {
        _pincode.text = saved['pincode'] as String;
      }
      if (saved['container'] is String &&
          (saved['container'] as String).isNotEmpty) {
        _container.text = saved['container'] as String;
      }
      if (saved['held'] is String && (saved['held'] as String).isNotEmpty) {
        _held.text = saved['held'] as String;
      }
      if (saved['dues'] is String && (saved['dues'] as String).isNotEmpty) {
        _dues.text = saved['dues'] as String;
      }
      if (saved['start_sub'] is bool) _startSub = saved['start_sub'] as bool;
      if (saved['is_office'] is bool) _isOffice = saved['is_office'] as bool;
      if (saved['schedule'] is String) {
        _schedule = saved['schedule'] as String;
      }
      if (saved['sub_qty'] is int) _subQty = saved['sub_qty'] as int;
    });
  }

  void _saveDraftSoon() {
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'name': _name.text,
          'phone': _phone.text,
          'address': _address.text,
          'pincode': _pincode.text,
          'container': _container.text,
          'held': _held.text,
          'dues': _dues.text,
          'start_sub': _startSub,
          'is_office': _isOffice,
          'schedule': _schedule,
          'sub_qty': _subQty,
        }),
      );
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    for (final c in [_name, _phone, _address, _pincode, _container, _held, _dues]) {
      c.removeListener(_saveDraftSoon);
    }
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _pincode.dispose();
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

  Future<void> _captureGpsPin() async {
    if (_detectingPin || _saving) return;
    setState(() => _detectingPin = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!mounted) return;
        showAppToast(
          context,
          'Location permission needed to capture GPS pin.',
          tone: AppToastTone.error,
        );
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      setState(() {
        _lat = pos.latitude;
        _lng = pos.longitude;
      });
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        'Could not read GPS — address text will be geocoded automatically.',
        tone: AppToastTone.info,
      );
    } finally {
      if (mounted) setState(() => _detectingPin = false);
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false) || _saving || _saved) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      var resolvedLat = _lat;
      var resolvedLng = _lng;
      final addrText = _address.text.trim();
      final pinText = _pincode.text.trim();
      if ((resolvedLat == null || resolvedLng == null) && addrText.isNotEmpty) {
        final geo = await OsmGeocoder.geocodeBestEffort(
          address: addrText,
          pincode: pinText,
        );
        if (geo != null) {
          resolvedLat = geo.lat;
          resolvedLng = geo.lng;
        }
      }
      final containerRupees = int.parse(_container.text.trim());
      final heldCount = int.tryParse(_held.text.trim()) ?? 0;
      final duesRupees = int.tryParse(_dues.text.trim()) ?? 0;
      await widget.controller.addCustomer(
        name: _name.text.trim(),
        phone: _phone.text.trim(),
        address: addrText,
        pincode: pinText,
        lat: resolvedLat,
        lng: resolvedLng,
        containerPaise: containerRupees * 100,
        openingHeld: heldCount.clamp(0, 50),
        openingDuesPaise: (duesRupees * 100).clamp(0, 500000),
        startSubscription: _startSub,
        isOffice: _isOffice,
        scheduleType: _schedule,
        subQty: _subQty,
      );
      if (!mounted) return;
      unawaited(FormDraftStore.clear(_draftId));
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
        _error = friendlyErrorText(e, fallback: 'Could not save customer');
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
    return PopScope(
      canPop: !_saving && !_saved,
      child: AppSheet(
        title: vtr('पुराना ग्राहक जोड़ें', 'Add customer'),
        onClose: (_saving || _saved)
            ? null
            : () => Navigator.of(context).pop(false),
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
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: ShodashaTheme.mutedOf(context),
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
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Flexible(
                    child: TextButton.icon(
                      onPressed: _detectingPin || _saving ? null : _captureGpsPin,
                      icon: Icon(
                        _lat != null
                            ? Icons.location_on_rounded
                            : Icons.my_location_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _detectingPin
                            ? 'Capturing GPS…'
                            : (_lat != null && _lng != null
                                ? 'Pin saved (${_lat!.toStringAsFixed(4)}, ${_lng!.toStringAsFixed(4)})'
                                : 'Capture GPS pin (optional)'),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              Text(
                vtr(
                  'कस्टम जार रेट (₹20 – ₹100)',
                  'Custom jar rate (₹20 – ₹100)',
                ),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: _container,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: const InputDecoration(
                  labelText: '20L Water Container rate (₹)',
                  prefixText: '₹ ',
                ),
                validator: (v) => _validateRate(v, 'Container rate'),
              ),
              const SizedBox(height: AppSpacing.xl),
              Text(
                vtr('पुराना हिसाब (रजिस्टर से)', 'Opening register balance'),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.inkOf(context),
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
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _isOffice,
                activeTrackColor: ShodashaTheme.blueAccentOf(context),
                title: Text(
                  vtr(
                    'ऑफिस ग्राहक (बल्क 100 जार तक)',
                    'Office account (bulk up to 100 jars/day)',
                  ),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Monthly dues billing · no ₹2,000 COD cap',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
                onChanged: (v) => setState(() {
                  _isOffice = v;
                  if (!v && _subQty > 10) _subQty = 10;
                }),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _startSub,
                activeTrackColor: ShodashaTheme.blueAccentOf(context),
                title: Text(
                  vtr('मंथली COD प्लान शुरू करें', 'Start monthly COD plan'),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Auto-schedules morning orders with daily OTP',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
                onChanged: (v) => setState(() => _startSub = v),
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
                        child: Row(
                          children: [
                            Expanded(
                              child: SegmentedButton<String>(
                                segments: const [
                                  ButtonSegment(
                                    value: 'daily',
                                    label: Text('Daily'),
                                  ),
                                  ButtonSegment(
                                    value: 'alternate',
                                    label: Text('Alternate'),
                                  ),
                                ],
                                selected: {_schedule},
                                onSelectionChanged: (v) =>
                                    setState(() => _schedule = v.first),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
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
                              onPressed: _subQty < (_isOffice ? 100 : 10)
                                  ? () => setState(() => _subQty++)
                                  : null,
                              icon: const Icon(Icons.add_circle_outline),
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
                    color: ShodashaTheme.dangerTintOf(context),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                    border: Border.all(
                      color: ShodashaTheme.dangerInkOf(
                        context,
                      ).withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: ShodashaTheme.dangerInkOf(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              AppGradientButton(
                label: vtr('ग्राहक सेव करें', 'Save customer'),
                icon: Icons.check_rounded,
                busy: _saving,
                success: _saved,
                busyLabel: 'Saving…',
                successLabel: vtr('ग्राहक सेव हुआ', 'Customer saved'),
                enabled: !_saving && !_saved,
                onTap: _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
