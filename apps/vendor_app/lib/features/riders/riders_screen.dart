// Riders screen: emerald liquid-glass fleet management, bottom-sheet
// registration, one-time sign-in code sheet, and explicit _RidersLoadState.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import '../tracking/fleet_map_sheet.dart';
import '../tracking/rider_live_card.dart';
import '../tracking/tracking_controller.dart';

enum _RidersLoadState { loading, error, ready }

class RidersScreen extends StatefulWidget {
  const RidersScreen({super.key, required this.api, this.tracking});

  final ApiClient? api;
  final VendorTrackingController? tracking;

  @override
  State<RidersScreen> createState() => _RidersScreenState();
}

class _RidersScreenState extends State<RidersScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  List<dynamic> _riders = [];
  _RidersLoadState _loadState = _RidersLoadState.loading;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRiders();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRiders() async {
    if (widget.api == null) {
      setState(() {
        _loadState = _RidersLoadState.ready;
        _riders = [];
      });
      return;
    }
    setState(() {
      _loadState = _RidersLoadState.loading;
      _error = null;
    });
    try {
      final list = await widget.api!.listRiders();
      if (mounted) {
        setState(() {
          _riders = list;
          _loadState = _RidersLoadState.ready;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loadState = _RidersLoadState.error;
        });
      }
    }
  }

  void _openAddRiderSheet() {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final monthlyCtrl = TextEditingController();
    final feeCtrl = TextEditingController();
    String? formError;
    bool busy = false;
    bool saved = false;

    showAppSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => PopScope(
          canPop: !busy && !saved,
          child: AppSheet(
            title: vtr('नया राइडर जोड़ें', 'Add delivery rider'),
            onClose: (busy || saved) ? null : () => Navigator.of(ctx).pop(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  vtr(
                    'राइडर इस मोबाइल नंबर और 6-अंकीय कोड से राइडर ऐप में लॉगिन करेगा।',
                    'Rider logs in to the Rider App using this mobile number and the 6-digit sign-in code.',
                  ),
                  style: TextStyle(
                    fontSize: 13,
                    color: ShodashaTheme.mutedOf(ctx),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: nameCtrl,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: vtr('राइडर का नाम', 'Rider full name'),
                    hintText: 'e.g. Ramesh Kumar',
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  maxLength: 10,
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
                      'मोबाइल नंबर (10 अंक)',
                      'Mobile number (10 digits)',
                    ),
                    hintText: 'e.g. 9876543210',
                    counterText: '',
                    prefixText: '+91 ',
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: monthlyCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Monthly pay (₹)',
                          hintText: 'Optional',
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextField(
                        controller: feeCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Per-stop fee (₹)',
                          hintText: '0',
                        ),
                      ),
                    ),
                  ],
                ),
                if (formError != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    formError!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ShodashaTheme.dangerInkOf(ctx),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppGradientButton(
                  label: vtr('राइडर रजिस्टर करें', 'Register rider'),
                  icon: Icons.person_add_alt_1_rounded,
                  busy: busy,
                  success: saved,
                  busyLabel: 'Saving…',
                  successLabel: 'Registered',
                  enabled: !busy && !saved,
                  onTap: () async {
                    final name = nameCtrl.text.trim();
                    final phone = phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
                    if (name.length < 2) {
                      setModalState(
                        () => formError = 'Enter a valid rider name',
                      );
                      return;
                    }
                    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(phone)) {
                      setModalState(
                        () => formError = 'Enter a valid 10-digit phone number (starting 6–9)',
                      );
                      return;
                    }
                    setModalState(() {
                      busy = true;
                      formError = null;
                    });
                    try {
                      final mText = monthlyCtrl.text.trim();
                      final fText = feeCtrl.text.trim();
                      final monthlyPaise = mText.isEmpty
                          ? null
                          : (int.parse(mText) * 100);
                      final feePaise = fText.isEmpty
                          ? 0
                          : (int.parse(fText) * 100);
                      final rider = await widget.api!.createRider(
                        name: name,
                        phone: phone,
                        monthlyPayPaise: monthlyPaise,
                        perStopFeePaise: feePaise,
                      );
                      if (ctx.mounted) {
                        setModalState(() {
                          busy = false;
                          saved = true;
                        });
                      }
                      await Future<void>.delayed(
                        const Duration(milliseconds: 480),
                      );
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop();
                      }
                      if (mounted) {
                        _loadRiders();
                        final code = rider['access_code'] as String?;
                        if (code != null) {
                          await _showCodeSheet(name, phone, code);
                        }
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        setModalState(() {
                          busy = false;
                          formError = e.toString().replaceFirst(
                            'Exception: ',
                            '',
                          );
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
    ).whenComplete(() {
      nameCtrl.dispose();
      phoneCtrl.dispose();
      monthlyCtrl.dispose();
      feeCtrl.dispose();
    });
  }

  Future<void> _showCodeSheet(String name, String phone, String code) {
    return showAppSheet<void>(
      context: context,
      builder: (ctx) => AppSheet(
        title: vtr('राइडर साइन-इन कोड', 'Rider sign-in code'),
        onClose: () => Navigator.of(ctx).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              vtr(
                '$name की शिफ्ट $phone पर इस कोड से शुरू होगी। कोड केवल एक बार दिखता है।',
                '$name starts their shift on $phone with this code. It is shown only once.',
              ),
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: ShodashaTheme.inkSecondaryOf(ctx),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: ShodashaTheme.successTintOf(ctx),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  border: Border.all(
                    color: ShodashaTheme.successInkOf(ctx).withValues(alpha: 0.35),
                  ),
                ),
                child: SelectableText(
                  code,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 6,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: ShodashaTheme.successInkOf(ctx),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            AppGradientButton(
              label: vtr('ठीक है', 'Done'),
              icon: Icons.check_rounded,
              onTap: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _reissueCode(Map<String, dynamic> rider) async {
    final name = rider['name']?.toString() ?? 'Rider';
    final phone = rider['phone']?.toString() ?? '';
    final confirmed = await showConfirmSheet(
      context: context,
      title: vtr('नया कोड बनाएँ?', 'Issue new sign-in code?'),
      message: vtr(
        '$name का पुराना 6-अंकीय कोड बंद हो जाएगा। नया कोड बनाएँ?',
        'This replaces $name\'s existing 6-digit login code. Issue a new code?',
      ),
      confirmLabel: vtr('नया कोड बनाएँ', 'Issue new code'),
      cancelLabel: vtr('रद्द करें', 'Cancel'),
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await widget.api!.reissueRiderCode(rider['id'].toString());
      final code = res['access_code'] as String?;
      if (code != null && mounted) await _showCodeSheet(name, phone, code);
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e is ApiException
              ? e.message
              : e.toString().replaceFirst('Exception: ', ''),
          tone: AppToastTone.error,
        );
      }
    }
  }

  Future<void> _openEditRiderSheet(Map<String, dynamic> r) async {
    if (widget.api == null) return;
    final saved = await showAppSheet<bool>(
      context: context,
      builder: (_) => _EditRiderSheet(api: widget.api!, rider: r),
    );
    if (saved == true && mounted) {
      _loadRiders();
    }
  }

  Future<void> _deleteRider(Map<String, dynamic> rider) async {
    final name = rider['name']?.toString() ?? 'Rider';
    final riderId = rider['id']?.toString() ?? '';
    final confirmed = await showConfirmSheet(
      context: context,
      title: vtr('राइडर हटाएं', 'Remove rider?'),
      message: vtr(
        'क्या आप $name को अपनी एजेंसी से हटाना चाहते हैं? उनका लॉगिन कोड रद्द हो जाएगा और उनके पेंडिंग ऑर्डर अनअसाइन हो जाएंगे।',
        'Remove $name from your agency? Their login access will be revoked and pending orders will be unassigned.',
      ),
      confirmLabel: vtr('हटाएं', 'Remove rider'),
      cancelLabel: vtr('रद्द करें', 'Cancel'),
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api!.deleteRider(riderId);
      if (mounted) {
        showAppToast(
          context,
          vtr('$name को हटा दिया गया है', '$name has been removed'),
          tone: AppToastTone.success,
        );
        _loadRiders();
      }
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e is ApiException
              ? e.message
              : e.toString().replaceFirst('Exception: ', ''),
          tone: AppToastTone.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                  title: vtr('डिलीवरी राइडर', 'Delivery Riders'),
                  showBack: false,
                  trailing: BubbleIconGroup(
                    actions: [
                      if (widget.tracking != null)
                        BubbleIconAction(
                          icon: Icons.map_outlined,
                          tooltip: vtr('लाइव मैप', 'Live fleet map'),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => VendorFleetMapScreen(
                                controller: widget.tracking!,
                              ),
                            ),
                          ),
                        ),
                      BubbleIconAction(
                        icon: Icons.refresh_rounded,
                        tooltip: 'Refresh',
                        onPressed: _loadState == _RidersLoadState.loading
                            ? () {}
                            : _loadRiders,
                      ),
                    ],
                  ),
                ),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    switch (_loadState) {
      case _RidersLoadState.loading:
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
          children: const [
            ShimmerSkeleton(height: 88, radius: 22),
            SizedBox(height: 16),
            ShimmerSkeleton(height: 76),
            SizedBox(height: 10),
            ShimmerSkeleton(height: 76),
          ],
        );
      case _RidersLoadState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LiquidGlassIcon(
                  icon: Icons.error_outline_rounded,
                  color: ShodashaTheme.dangerInkOf(context),
                  size: 60,
                  iconSize: 28,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  _error ?? 'Could not load riders',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: 'Retry',
                  expand: false,
                  onPressed: _loadRiders,
                ),
              ],
            ),
          ),
        );
      case _RidersLoadState.ready:
        return PrimaryScrollController(
          controller: _scrollCtrl,
          child: Scrollbar(
            controller: _scrollCtrl,
            child: ListView(
              controller: _scrollCtrl,
              padding: EdgeInsets.fromLTRB(
                24,
                4,
                24,
                BottomPadding.of(context, minimum: 116),
              ),
              children: [
                LiquidGlassCard(
                  tinted: true,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: ShodashaTheme.successInkOf(context),
                        size: 20,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              vtr(
                                'राइडर लॉगिन क्रेडेंशियल्स',
                                'Rider App sign-in credentials',
                              ),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: ShodashaTheme.successInkOf(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              vtr(
                                'राइडर शोडष राइडर ऐप में अपना रजिस्टर्ड मोबाइल नंबर और साइन-इन कोड डालकर लॉगिन करते हैं। कोड भूल जाने पर यहाँ Key आइकन से नया कोड बनाएँ।',
                                'Riders sign in with their mobile number and 6-digit code. Tap the key icon on any rider to issue a new code.',
                              ),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ShodashaTheme.inkSecondaryOf(context),
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                SectionHeader(
                  title: vtr(
                    'पंजीकृत राइडर (${_riders.length})',
                    'Registered riders (${_riders.length})',
                  ),
                  trailing: TextButton.icon(
                    onPressed: _openAddRiderSheet,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(vtr('राइडर जोड़ें', 'Add rider')),
                  ),
                ),
                if (_riders.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.surfaceOf(context),
                      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                      border: Border.all(color: ShodashaTheme.borderOf(context)),
                    ),
                    child: Column(
                      children: [
                        const LiquidGlassIcon(
                          icon: Icons.two_wheeler_outlined,
                          size: 56,
                          iconSize: 26,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          vtr(
                            'कोई राइडर नहीं जुड़ा है',
                            'No delivery riders registered yet',
                          ),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15.5,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          vtr(
                            'नीचे दिए गए बटन से अपने डिलीवरी बॉय का मोबाइल नंबर जोड़ें।',
                            'Add your delivery riders so they can access their daily route.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: ShodashaTheme.mutedOf(context),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        AppGradientButton(
                          label: vtr('नया राइडर जोड़ें', 'Add rider'),
                          icon: Icons.person_add_alt_1_rounded,
                          onTap: _openAddRiderSheet,
                        ),
                      ],
                    ),
                  )
                else
                  for (final r in _riders)
                    _riderTile(Map<String, dynamic>.from(r as Map)),
              ],
            ),
          ),
        );
    }
  }

  Widget _riderTile(Map<String, dynamic> r) {
    final rid = (r['id'] ?? r['rider_id'] ?? '').toString();
    final name = r['name']?.toString() ?? 'Rider';
    final phone = r['phone']?.toString() ?? '';
    final isSuspended = r['suspended'] == 1 || r['suspended'] == true;
    final live = widget.tracking?.riderById(rid);
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: ShodashaTheme.surfaceOf(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            side: BorderSide(color: ShodashaTheme.borderOf(context)),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: isSuspended
                  ? ShodashaTheme.borderOf(context)
                  : ShodashaTheme.successTintOf(context),
              child: Icon(
                Icons.two_wheeler_rounded,
                color: isSuspended
                    ? ShodashaTheme.mutedOf(context)
                    : ShodashaTheme.successInkOf(context),
                size: 20,
              ),
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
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
                    color: isSuspended
                        ? ShodashaTheme.borderOf(context)
                        : ShodashaTheme.successTintOf(context),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isSuspended ? 'Suspended' : 'Active',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: isSuspended
                          ? ShodashaTheme.mutedOf(context)
                          : ShodashaTheme.successInkOf(context),
                    ),
                  ),
                ),
                if (live != null) ...[
                  const SizedBox(width: 6),
                  RiderFreshnessBadge(freshness: live.freshness),
                ],
              ],
            ),
            subtitle: () {
              final monthly = (r['monthly_pay_paise'] as num?)?.toInt();
              final fee = (r['per_stop_fee_paise'] as num?)?.toInt() ?? 0;
              final payParts = <String>[
                if (monthly != null) '₹${monthly ~/ 100}/mo',
                if (fee > 0) '₹${fee ~/ 100}/stop',
              ];
              final base = live != null ? '$phone · ${live.ageLabel}' : phone;
              final subText = payParts.isEmpty
                  ? base
                  : '$base · ${payParts.join(' + ')}';
              return Text(
                subText,
                style: TextStyle(
                  fontSize: 12.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: ShodashaTheme.mutedOf(context),
                ),
              );
            }(),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: 'Edit rider & pay',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: () => _openEditRiderSheet(r),
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: vtr('नया साइन-इन कोड', 'New sign-in code'),
                  icon: const Icon(Icons.key_rounded, size: 20),
                  onPressed: () => _reissueCode(r),
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: vtr('राइडर हटाएं', 'Delete Rider'),
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: ShodashaTheme.dangerInkOf(context),
                  ),
                  onPressed: () => _deleteRider(r),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditRiderSheet extends StatefulWidget {
  const _EditRiderSheet({required this.api, required this.rider});

  final ApiClient api;
  final Map<String, dynamic> rider;

  @override
  State<_EditRiderSheet> createState() => _EditRiderSheetState();
}

class _EditRiderSheetState extends State<_EditRiderSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _monthlyCtrl;
  late final TextEditingController _feeCtrl;
  String? _formError;
  bool _busy = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.rider['name']?.toString() ?? '',
    );
    final mInit = (widget.rider['monthly_pay_paise'] as num?)?.toInt();
    final fInit = (widget.rider['per_stop_fee_paise'] as num?)?.toInt() ?? 0;
    _monthlyCtrl = TextEditingController(
      text: mInit != null ? '${mInit ~/ 100}' : '',
    );
    _feeCtrl = TextEditingController(text: fInit > 0 ? '${fInit ~/ 100}' : '0');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _monthlyCtrl.dispose();
    _feeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() => _formError = 'Enter a valid rider name');
      return;
    }
    final mText = _monthlyCtrl.text.trim();
    final fText = _feeCtrl.text.trim();
    final monthlyPaise = mText.isEmpty ? null : (int.parse(mText) * 100);
    final feePaise = fText.isEmpty ? 0 : (int.parse(fText) * 100);
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      final rid = (widget.rider['id'] ?? widget.rider['rider_id'] ?? '')
          .toString();
      await widget.api.updateRider(
        riderId: rid,
        name: name,
        monthlyPayPaise: monthlyPaise,
        includeMonthlyPay: true,
        perStopFeePaise: feePaise,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _formError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy && !_saved,
      child: AppSheet(
        title: 'Edit rider & pay',
        onClose: (_busy || _saved) ? null : () => Navigator.of(context).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Rider full name'),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _monthlyCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Monthly pay (₹)',
                      hintText: 'Blank for none',
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextField(
                    controller: _feeCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Per-stop fee (₹)',
                      hintText: '0',
                    ),
                  ),
                ),
              ],
            ),
            if (_formError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _formError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ShodashaTheme.dangerInkOf(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            AppGradientButton(
              label: 'Save rider',
              icon: Icons.check_rounded,
              busy: _busy,
              success: _saved,
              busyLabel: 'Saving…',
              successLabel: 'Saved',
              enabled: !_busy && !_saved,
              onTap: _submit,
            ),
          ],
        ),
      ),
    );
  }
}
