// Profile: vendor card from /auth/me + server profile + language switch +
// planned leaves (AppSheet) + WhatsApp support + logout confirmation sheet.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show kSupportPhone, ApiClient, friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import '../auth/auth_controller.dart';
import '../legal/privacy_policy_screen.dart';

enum _ProfileLoadState { loading, error, ready }

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.auth,
    required this.meLoader,
    this.profileLoader,
    this.profileSaver,
    this.api,
  });

  final AuthController auth;
  final Future<Map<String, dynamic>> Function() meLoader;
  final Future<Map<String, dynamic>> Function()? profileLoader;
  final Future<Map<String, dynamic>> Function(Map<String, String> fields)?
      profileSaver;
  final ApiClient? api;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  Map<String, dynamic>? _me;
  _ProfileLoadState _loadState = _ProfileLoadState.loading;
  String? _error;

  Map<String, dynamic>? _profile;
  bool _saving = false;
  bool _profileSaved = false;
  bool _loggedOut = false;
  String? _profileNotice;
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _hours;

  List<dynamic> _leaves = [];
  bool _leavesLoading = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _phone = TextEditingController();
    _address = TextEditingController();
    _hours = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _hours.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadState = _ProfileLoadState.loading;
      _error = null;
    });
    try {
      _me = await widget.meLoader();
      final loader = widget.profileLoader;
      if (loader != null) {
        _profile = await loader();
        _name.text = (_profile?['name'] ?? '') as String;
        _phone.text = (_profile?['phone'] ?? '') as String;
        _address.text = (_profile?['address'] ?? '') as String;
        _hours.text = (_profile?['hours'] ?? '') as String;
      }
      await _loadLeaves();
      if (mounted) setState(() => _loadState = _ProfileLoadState.ready);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not load profile';
          _loadState = _ProfileLoadState.error;
        });
      }
    }
  }

  Future<void> _loadLeaves() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _leavesLoading = true);
    try {
      final list = await api.listLeaves();
      if (mounted) setState(() => _leaves = list);
    } catch (_) {}
    if (mounted) setState(() => _leavesLoading = false);
  }

  Future<void> _requestLeaveSheet() async {
    final api = widget.api;
    if (api == null) return;
    DateTime? start;
    DateTime? end;
    final reasonCtrl = TextEditingController();

    final ok = await showAppSheet<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => AppSheet(
          title: 'Request planned leave',
          onClose: () => Navigator.of(ctx).pop(false),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select dates so admin can assign a backup partner for your route.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: ShodashaTheme.mutedOf(ctx),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.calendar_today_rounded,
                  color: ShodashaTheme.successInkOf(ctx),
                ),
                title: Text(
                  start == null
                      ? 'Start date'
                      : '${start!.year}-${start!.month.toString().padLeft(2, '0')}-${start!.day.toString().padLeft(2, '0')}',
                ),
                trailing: Text(
                  'Select',
                  style: TextStyle(
                    color: ShodashaTheme.successInkOf(ctx),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: DateTime.now().add(const Duration(days: 1)),
                    firstDate: DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 90)),
                  );
                  if (picked != null) {
                    setSheetState(() {
                      start = picked;
                      if (end != null && end!.isBefore(start!)) end = start;
                    });
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.event_rounded,
                  color: ShodashaTheme.successInkOf(ctx),
                ),
                title: Text(
                  end == null
                      ? 'End date'
                      : '${end!.year}-${end!.month.toString().padLeft(2, '0')}-${end!.day.toString().padLeft(2, '0')}',
                ),
                trailing: Text(
                  'Select',
                  style: TextStyle(
                    color: ShodashaTheme.successInkOf(ctx),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate:
                        start ?? DateTime.now().add(const Duration(days: 1)),
                    firstDate: start ?? DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 90)),
                  );
                  if (picked != null) {
                    setSheetState(() => end = picked);
                  }
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason (optional)',
                  hintText: 'e.g. Family function, medical',
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Send leave request',
                kind: AppButtonKind.primary,
                onPressed: (start == null || end == null)
                    ? null
                    : () => Navigator.of(ctx).pop(true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true && start != null && end != null && mounted) {
      final sStr =
          '${start!.year}-${start!.month.toString().padLeft(2, '0')}-${start!.day.toString().padLeft(2, '0')}';
      final eStr =
          '${end!.year}-${end!.month.toString().padLeft(2, '0')}-${end!.day.toString().padLeft(2, '0')}';
      try {
        await api.requestLeave(
          startDate: sStr,
          endDate: eStr,
          reason: reasonCtrl.text.trim(),
        );
        if (mounted) {
          showAppToast(
            context,
            vtr(
              'छुट्टी का अनुरोध भेज दिया गया है।',
              'Leave request sent for admin review.',
            ),
            tone: AppToastTone.success,
          );
          _loadLeaves();
        }
      } catch (err) {
        if (mounted) {
          showAppToast(
            context,
            friendlyErrorText(err, fallback: 'Could not send leave request.'),
            tone: AppToastTone.error,
          );
        }
      }
    }
    reasonCtrl.dispose();
  }

  Future<void> _whatsapp() async {
    final digits = kSupportPhone.replaceAll(RegExp(r'\D'), '');
    final uri = Uri.parse('https://wa.me/$digits');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _saveProfile() async {
    final saver = widget.profileSaver;
    if (saver == null || _saving || _profileSaved) return;
    final rawPhone = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (rawPhone.isNotEmpty && !RegExp(r'^[6-9]\d{9}$').hasMatch(rawPhone)) {
      setState(
        () => _profileNotice = vtr(
          'सही 10 अंकों का मोबाइल नंबर दर्ज करें',
          'Enter a valid 10-digit mobile number',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _profileSaved = false;
      _profileNotice = null;
    });
    try {
      final saved = await saver({
        'name': _name.text.trim(),
        'phone': rawPhone,
        'address': _address.text.trim(),
        'hours': _hours.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _profile = saved;
        _saving = false;
        _profileSaved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (mounted) setState(() => _profileSaved = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _profileNotice = vtr(
          'सहेजा नहीं जा सका — फिर से प्रयास करें',
          'Could not save — please try again',
        );
      });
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
                  title: vtr('प्रोफ़ाइल', 'Profile'),
                  showBack: true,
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
      case _ProfileLoadState.loading:
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
          children: const [
            ShimmerSkeleton(height: 92, radius: 22),
            SizedBox(height: 12),
            ShimmerSkeleton(height: 124, radius: 22),
          ],
        );
      case _ProfileLoadState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error ?? 'Could not load profile', textAlign: TextAlign.center),
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: 'Try again',
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: _load,
                ),
              ],
            ),
          ),
        );
      case _ProfileLoadState.ready:
        break;
    }

    final user = (_me?['user'] as Map<String, dynamic>?) ?? {};
    final phone = (user['phone'] ?? '') as String;
    return PrimaryScrollController(
      controller: _scrollCtrl,
      child: Scrollbar(
        controller: _scrollCtrl,
        child: ListView(
          controller: _scrollCtrl,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            24,
            4,
            24,
            BottomPadding.of(context, minimum: 28),
          ),
          children: [
            LiquidGlassCard(
              tinted: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (user['name'] ?? 'Vendor') as String,
                    style: ShodashaType.titleOf(context),
                  ),
                  if (phone.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      phone,
                      style: TextStyle(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: ShodashaTheme.inkSecondaryOf(context),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    vtr(
                      'भूमिका: वेंडर पार्टनर • भाषा: हिंदी',
                      'Role: Vendor Partner · Language: English',
                    ),
                    style: ShodashaType.microOf(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            const ShodashaThemeSelector(),
            const SizedBox(height: AppSpacing.md),
            LiquidGlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    vtr('भाषा चुनें (Language)', 'Select Language (भाषा)'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    vtr(
                      'ऐप की भाषा चुनें — सभी स्क्रीन तुरंत बदल जाएंगी',
                      'Choose preferred app language — updates all screens instantly',
                    ),
                    style: TextStyle(
                      color: ShodashaTheme.mutedOf(context),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment<String>(
                        value: 'hi',
                        label: Text('हिंदी (Hindi)'),
                        icon: Icon(Icons.language),
                      ),
                      ButtonSegment<String>(
                        value: 'en',
                        label: Text('English'),
                        icon: Icon(Icons.translate),
                      ),
                    ],
                    selected: {VendorLocaleController.instance.lang},
                    onSelectionChanged: (selection) {
                      final selected = selection.first;
                      VendorLocaleController.instance.setLanguage(selected);
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
            if (widget.profileLoader != null) ...[
              SectionHeader(title: vtr('दुकान प्रोफ़ाइल', 'Shop profile')),
              LiquidGlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _name,
                      decoration: InputDecoration(
                        labelText: vtr('नाम', 'Name'),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      autocorrect: false,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(10),
                      ],
                      decoration: InputDecoration(
                        labelText: vtr('फ़ोन', 'Phone'),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    TextField(
                      controller: _address,
                      decoration: InputDecoration(
                        labelText: vtr('पता', 'Address'),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    TextField(
                      controller: _hours,
                      decoration: InputDecoration(
                        labelText: vtr(
                          'समय (जैसे 8 AM - 8 PM)',
                          'Hours (e.g. 8 AM - 8 PM)',
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AppButton(
                      label: vtr('सहेजें', 'Save'),
                      kind: AppButtonKind.primary,
                      busy: _saving,
                      success: _profileSaved,
                      busyLabel: vtr('सहेज रहे हैं…', 'Saving…'),
                      successLabel: vtr('सहेजा गया', 'Saved'),
                      onPressed:
                          (_saving || _profileSaved) ? null : _saveProfile,
                    ),
                    if (_profileNotice != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _profileNotice!,
                          style: TextStyle(
                            color: ShodashaTheme.mutedOf(context),
                            fontSize: 13,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (widget.api != null) ...[
              SectionHeader(
                title: vtr('छुट्टी का आवेदन', 'Planned leave'),
                trailing: IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: _leavesLoading ? null : _loadLeaves,
                  tooltip: 'Refresh',
                ),
              ),
              LiquidGlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Request leave in advance so a backup partner can cover your route.',
                      style: TextStyle(
                        color: ShodashaTheme.mutedOf(context),
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AppButton(
                      label: 'Request planned leave',
                      kind: AppButtonKind.secondary,
                      icon: Icons.add_circle_outline_rounded,
                      onPressed: _requestLeaveSheet,
                    ),
                    const SizedBox(height: 12),
                    if (_leavesLoading)
                      const ShimmerSkeleton(height: 54)
                    else if (_leaves.isEmpty)
                      Text(
                        'No planned leave requests yet.',
                        style: TextStyle(
                          color: ShodashaTheme.mutedOf(context),
                          fontSize: 13,
                        ),
                      )
                    else
                      ..._leaves.map((l) {
                        final item = l as Map<String, dynamic>;
                        final status = (item['status'] ?? 'pending').toString();
                        final color = status == 'approved'
                            ? ShodashaTheme.successInkOf(context)
                            : (status == 'rejected'
                                ? ShodashaTheme.dangerInkOf(context)
                                : ShodashaTheme.warningInkOf(context));
                        final chipBg = status == 'approved'
                            ? ShodashaTheme.successTintOf(context)
                            : (status == 'rejected'
                                ? ShodashaTheme.dangerTintOf(context)
                                : ShodashaTheme.warningTintOf(context));
                        final label = status == 'approved'
                            ? vtr('मंज़ूर', 'Approved')
                            : (status == 'rejected'
                                ? vtr('रद्द', 'Rejected')
                                : vtr('समीक्षा में', 'Under review'));
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              ShodashaTheme.radiusSm,
                            ),
                            border: Border.all(
                              color: ShodashaTheme.borderOf(context),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${item['start_date']} to ${item['end_date']}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    if ((item['reason'] ?? '')
                                        .toString()
                                        .isNotEmpty)
                                      Text(
                                        '${item['reason']}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ShodashaTheme.mutedOf(context),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Chip(
                                label: Text(
                                  label,
                                  style: TextStyle(
                                    color: color,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                backgroundColor: chipBg,
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            if (widget.api != null) ...[
              AppButton(
                label: 'Privacy & Account Deletion',
                kind: AppButtonKind.secondary,
                icon: Icons.privacy_tip_outlined,
                onPressed: () => PrivacyPolicyScreen.open(
                  context,
                  onRequestDeletion: widget.api!.requestAccountDeletion,
                  onDeleted: () => widget.auth.logout(),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            AppButton(
              label: 'WhatsApp help ($kSupportPhone)',
              kind: AppButtonKind.secondary,
              icon: Icons.support_agent_outlined,
              onPressed: _whatsapp,
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Logout',
              kind: AppButtonKind.danger,
              icon: Icons.logout_rounded,
              success: _loggedOut,
              successLabel: 'Logged out',
              onPressed: _loggedOut
                  ? null
                  : () async {
                      final ok = await showConfirmSheet(
                        context: context,
                        title: vtr('लॉग आउट करें?', 'Log out?'),
                        message: vtr(
                          'क्या आप लॉग आउट करना चाहते हैं?',
                          'Are you sure you want to log out?',
                        ),
                        confirmLabel: 'Logout',
                        destructive: true,
                      );
                      if (ok != true || !mounted) return;
                      setState(() => _loggedOut = true);
                      await Future<void>.delayed(
                        const Duration(milliseconds: 300),
                      );
                      if (!mounted) return;
                      await widget.auth.logout();
                    },
            ),
          ],
        ),
      ),
    );
  }
}
