import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show DraftDebouncer, FormDraftStore;
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../legal/privacy_policy_screen.dart';
import '../tracking/permission_primer_sheet.dart';
import '../tracking/tracking_service.dart';

enum DutyToggleState { idle, updating }

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({
    super.key,
    required this.api,
    required this.dutyStatus,
    required this.dutyState,
    required this.summary,
    required this.onToggleDuty,
    required this.onLogout,
    this.onDutyChanged,
    this.tracking,
  });

  final ApiClient api;
  final String dutyStatus;
  final DutyToggleState dutyState;
  final Map<String, dynamic> summary;
  final Future<void> Function() onToggleDuty;
  final VoidCallback onLogout;
  final Future<void> Function(String status)? onDutyChanged;
  final RiderTrackingController? tracking;

  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  bool _loggingOut = false;
  bool _loggedOut = false;
  bool _pendingDeclaration = false;
  int _pendingSystemPaise = 0;
  Map<String, dynamic>? _earnings;

  @override
  void initState() {
    super.initState();
    _loadExtras();
  }

  @override
  void didUpdateWidget(covariant ShiftScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dutyStatus != widget.dutyStatus ||
        oldWidget.summary != widget.summary) {
      _loadExtras();
    }
  }

  Future<void> _loadExtras() async {
    try {
      final preview = await widget.api.getCashDeclarationPreview();
      if (mounted) {
        setState(() {
          _pendingDeclaration = preview['pending_declaration'] == true;
          _pendingSystemPaise =
              (preview['system_total_paise'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {
      // Best-effort refresh; UI remains responsive in offline/test mocks.
    }
    try {
      final earn = await widget.api.getRiderEarnings();
      if (mounted) {
        setState(() => _earnings = earn);
      }
    } catch (_) {}
  }

  Future<void> _confirmDutyChange(BuildContext context) async {
    if (widget.dutyState == DutyToggleState.updating ||
        _loggingOut ||
        _loggedOut) {
      return;
    }
    if (widget.dutyStatus == 'on_duty') {
      final ok = await showAppSheet<bool>(
        context: context,
        builder: (_) => _RiderCashDeclarationSheet(
          api: widget.api,
          dutyOff: true,
          fallbackSystemPaise:
              (widget.summary['cash_collected_today'] as num?)?.toInt() ?? 0,
        ),
      );
      if (ok != true || !mounted) return;
      if (widget.onDutyChanged != null) {
        await widget.onDutyChanged!('off_duty');
      } else {
        await widget.onToggleDuty();
      }
      await _loadExtras();
      return;
    }

    if (_pendingDeclaration) {
      final resolved = await showAppSheet<bool>(
        context: context,
        builder: (_) => _RiderCashDeclarationSheet(
          api: widget.api,
          dutyOff: false,
          fallbackSystemPaise: _pendingSystemPaise,
        ),
      );
      if (resolved != true || !mounted) return;
      setState(() {
        _pendingDeclaration = false;
        _pendingSystemPaise = 0;
      });
    }
    await widget.onToggleDuty();
    await _loadExtras();
  }

  Future<void> _confirmLogout(BuildContext context) async {
    if (_loggingOut || _loggedOut) return;
    final ok = await showConfirmSheet(
      context: context,
      title: 'End shift & log out?',
      message: 'Are you sure you want to log out of the rider app?',
      confirmLabel: 'Log Out',
      cancelLabel: 'Stay',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _loggingOut = true);
    await widget.api.logout();
    if (!mounted) return;
    setState(() {
      _loggingOut = false;
      _loggedOut = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mounted) widget.onLogout();
  }

  @override
  Widget build(BuildContext context) {
    final rider = widget.api.riderUser;
    final riderName = rider?['name']?.toString() ?? 'Rider';
    final phone = rider?['phone']?.toString() ?? '';
    final isOnDuty = widget.dutyStatus == 'on_duty';
    final updating = widget.dutyState == DutyToggleState.updating;

    final total = widget.summary['total'] as int? ?? 0;
    final delivered = widget.summary['delivered'] as int? ?? 0;
    final pending = widget.summary['pending'] as int? ?? 0;
    final cashCollectedPaise =
        widget.summary['cash_collected_today'] as int? ?? 0;
    final monthlyPayPaise = (_earnings?['monthly_pay_paise'] as num?)?.toInt();
    final perStopFeePaise =
        (_earnings?['per_stop_fee_paise'] as num?)?.toInt() ?? 0;
    final showEarnings =
        _earnings != null && (perStopFeePaise > 0 || monthlyPayPaise != null);

    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RiderPageHeader(
                      title: 'Shift & account',
                      subtitle: riderName,
                    ),
                    Expanded(
                      child: Scrollbar(
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            0,
                            24,
                            64 + MediaQuery.viewPaddingOf(context).bottom + 24,
                          ),
                          children: [
                            if (_pendingDeclaration) ...[
                              Container(
                                padding: const EdgeInsets.all(AppSpacing.md),
                                decoration: BoxDecoration(
                                  color: ShodashaTheme.warningTintOf(context),
                                  borderRadius: BorderRadius.circular(
                                    ShodashaTheme.radiusSm,
                                  ),
                                  border: Border.all(
                                    color: ShodashaTheme.warningInkOf(context)
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.payments_outlined,
                                      size: 18,
                                      color: ShodashaTheme.warningInkOf(context),
                                    ),
                                    const SizedBox(width: AppGrid.x1),
                                    Expanded(
                                      child: Text(
                                        'Cash declaration required: declare shift cash (₹${(_pendingSystemPaise / 100).round()}) before starting your next shift.',
                                        style: ShodashaType.micro.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: ShodashaTheme.warningInkOf(
                                            context,
                                          ),
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: AppGrid.x2),
                            ],
                            LiquidGlassCard(
                              tinted: true,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      LiquidGlassIcon(
                                        icon: isOnDuty
                                            ? Icons.two_wheeler_rounded
                                            : Icons
                                                  .pause_circle_outline_rounded,
                                        color: isOnDuty
                                            ? ShodashaTheme.blueAccentOf(context)
                                            : ShodashaTheme.warningInkOf(
                                                context,
                                              ),
                                      ),
                                      const SizedBox(width: AppGrid.x2),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              isOnDuty ? 'On duty' : 'Off duty',
                                              style: ShodashaType.title.copyWith(
                                                color: ShodashaTheme.inkOf(
                                                  context,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(
                                              height: AppGrid.iconGap,
                                            ),
                                            Text(
                                              isOnDuty
                                                  ? 'Ready to deliver today’s stops'
                                                  : 'Delivery actions are paused',
                                              style: ShodashaType.micro.copyWith(
                                                color: ShodashaTheme.mutedOf(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppGrid.x3),
                                  if (isOnDuty)
                                    AppButton(
                                      label: 'Go Off Duty',
                                      kind: AppButtonKind.secondary,
                                      busy: updating,
                                      busyLabel: 'Going off duty…',
                                      onPressed: updating
                                          ? null
                                          : () => _confirmDutyChange(context),
                                    )
                                  else
                                    AppGradientButton(
                                      label: 'Start Duty',
                                      icon: Icons.play_arrow_rounded,
                                      busy: updating,
                                      busyLabel: 'Starting duty…',
                                      onTap: updating
                                          ? null
                                          : () => _confirmDutyChange(context),
                                    ),
                                ],
                              ),
                            ),

                            if (widget.tracking != null) ...[
                              const SectionHeader(title: 'Location sharing'),
                              TrackingStatusCard(tracking: widget.tracking!),
                            ],
                            const SectionHeader(title: "Today's progress"),
                            LiquidGlassCard(
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Total stops',
                                          value: '$total',
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Delivered',
                                          value: '$delivered',
                                          accent: ShodashaTheme.blueAccentOf(
                                            context,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Pending',
                                          value: '$pending',
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Cash collected today',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: ShodashaTheme.mutedOf(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      DewFlow(
                                        value: (cashCollectedPaise / 100)
                                            .round(),
                                        format: (v) => '₹$v',
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: ShodashaTheme.inkOf(context),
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

                            if (showEarnings) ...[
                              const SectionHeader(
                                title: 'Earnings (Estimated)',
                              ),
                              _RiderEarningsCard(earnings: _earnings!),
                            ],

                            const SectionHeader(title: 'Appearance'),
                            const ShodashaThemeSelector(),

                            const SectionHeader(title: 'Account'),
                            LiquidGlassCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      const LiquidGlassIcon(
                                        icon: Icons.person_outline_rounded,
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              riderName,
                                              style: ShodashaType.bodyBoldOf(
                                                context,
                                              ),
                                            ),
                                            if (phone.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                phone,
                                                style:
                                                    ShodashaType.microOf(
                                                      context,
                                                    ).copyWith(
                                                      fontFeatures: const [
                                                        FontFeature.tabularFigures(),
                                                      ],
                                                    ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.lg),
                                  AppButton(
                                    label: 'Privacy & Account Deletion',
                                    kind: AppButtonKind.secondary,
                                    icon: Icons.privacy_tip_outlined,
                                    onPressed: (_loggingOut || _loggedOut)
                                        ? null
                                        : () => PrivacyPolicyScreen.open(
                                            context,
                                            onRequestDeletion: widget
                                                .api
                                                .requestAccountDeletion,
                                            onDeleted: widget.onLogout,
                                          ),
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  AppButton(
                                    label: 'Log Out',
                                    kind: AppButtonKind.danger,
                                    icon: Icons.logout_rounded,
                                    busy: _loggingOut,
                                    success: _loggedOut,
                                    busyLabel: 'Logging out…',
                                    successLabel: 'Logged out',
                                    onPressed: (_loggingOut || _loggedOut)
                                        ? null
                                        : () => _confirmLogout(context),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value, this.accent});

  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: accent ?? ShodashaTheme.inkOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
      ],
    );
  }
}

class _RiderEarningsCard extends StatelessWidget {
  const _RiderEarningsCard({required this.earnings});

  final Map<String, dynamic> earnings;

  @override
  Widget build(BuildContext context) {
    final stopsToday = (earnings['stops_today'] as num?)?.toInt() ?? 0;
    final stopsMonth = (earnings['stops_month'] as num?)?.toInt() ?? 0;
    final monthlyPay = (earnings['monthly_pay_paise'] as num?)?.toInt();
    final perStopFee = (earnings['per_stop_fee_paise'] as num?)?.toInt() ?? 0;
    final estToday = (earnings['estimated_today_paise'] as num?)?.toInt() ?? 0;
    final estMonth = (earnings['estimated_month_paise'] as num?)?.toInt() ?? 0;

    return LiquidGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              LiquidGlassIcon(
                icon: Icons.account_balance_wallet_outlined,
                color: ShodashaTheme.blueAccentOf(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Estimated pay',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    Text(
                      monthlyPay != null && perStopFee > 0
                          ? '₹${monthlyPay ~/ 100}/mo base + ₹${perStopFee ~/ 100}/stop'
                          : perStopFee > 0
                          ? '₹${perStopFee ~/ 100} per delivered stop'
                          : '₹${(monthlyPay ?? 0) ~/ 100}/mo fixed retainer',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.mutedOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Estimate',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                ),
              ),
            ],
          ),
          if (perStopFee > 0) ...[
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: _StatCell(
                    label: 'Today ($stopsToday stops)',
                    value: '₹${(estToday / 100).round()}',
                    accent: ShodashaTheme.blueAccentOf(context),
                  ),
                ),
                Expanded(
                  child: _StatCell(
                    label: 'This month ($stopsMonth)',
                    value: '₹${(estMonth / 100).round()}',
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RiderCashDeclarationSheet extends StatefulWidget {
  const _RiderCashDeclarationSheet({
    required this.api,
    required this.dutyOff,
    required this.fallbackSystemPaise,
  });

  final ApiClient api;
  final bool dutyOff;
  final int fallbackSystemPaise;

  @override
  State<_RiderCashDeclarationSheet> createState() =>
      _RiderCashDeclarationSheetState();
}

class _RiderCashDeclarationSheetState
    extends State<_RiderCashDeclarationSheet> {
  late final TextEditingController _cashController;
  final _noteController = TextEditingController();
  final _draft = DraftDebouncer();
  static const _draftId = 'rider.cash_decl';
  late int _systemPaise = widget.fallbackSystemPaise;
  bool _loadingPreview = true;
  bool _submitting = false;
  bool _submitted = false;
  bool _hasSavedDraft = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cashController = TextEditingController(
      text: '${(widget.fallbackSystemPaise / 100).round()}',
    );
    _cashController.addListener(_saveDraftSoon);
    _noteController.addListener(_saveDraftSoon);
    _restoreDraft().then((_) => _fetchPreview());
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    _hasSavedDraft = true;
    if (saved['cash'] is String && (saved['cash'] as String).isNotEmpty) {
      _cashController.text = saved['cash'] as String;
    }
    if (saved['note'] is String) {
      _noteController.text = saved['note'] as String;
    }
    setState(() {});
  }

  void _saveDraftSoon() {
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'cash': _cashController.text,
          'note': _noteController.text,
        }),
      );
    });
  }

  Future<void> _fetchPreview() async {
    try {
      final p = await widget.api.getCashDeclarationPreview();
      final sys = (p['system_total_paise'] as num?)?.toInt();
      if (mounted && sys != null) {
        setState(() {
          _systemPaise = sys;
          if (!_hasSavedDraft) {
            _cashController.text = '${(sys / 100).round()}';
          }
        });
      }
    } catch (_) {
      // Fall back to passed shift summary if preview unavailable.
    } finally {
      if (mounted) setState(() => _loadingPreview = false);
    }
  }

  @override
  void dispose() {
    _draft.dispose();
    _cashController.removeListener(_saveDraftSoon);
    _noteController.removeListener(_saveDraftSoon);
    _cashController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || _submitted) return;
    final rs = int.tryParse(_cashController.text.trim());
    if (rs == null || rs < 0) {
      setState(() => _error = 'Enter a valid whole rupee amount (0 or more).');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.api.submitCashDeclaration(
        declaredPaise: rs * 100,
        note: _noteController.text.trim(),
        dutyOff: widget.dutyOff,
      );
      if (mounted) {
        unawaited(FormDraftStore.clear(_draftId));
        setState(() {
          _submitting = false;
          _submitted = true;
        });
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = friendlyErrorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _submitting;
    final declaredRs = int.tryParse(_cashController.text.trim()) ?? 0;
    final sysRs = (_systemPaise / 100).round();
    final varianceRs = declaredRs - sysRs;
    final varianceLabel = varianceRs == 0
        ? 'Exact match'
        : varianceRs < 0
        ? 'Short ₹${varianceRs.abs()}'
        : 'Excess ₹$varianceRs';
    final varianceColor = varianceRs == 0
        ? ShodashaTheme.successInkOf(context)
        : varianceRs < 0
        ? ShodashaTheme.dangerInkOf(context)
        : ShodashaTheme.blueAccentOf(context);
    final varianceBg = varianceRs == 0
        ? ShodashaTheme.successTintOf(context)
        : varianceRs < 0
        ? ShodashaTheme.dangerTintOf(context)
        : ShodashaTheme.blueTintOf(context);

    return AppSheet(
      title: widget.dutyOff ? 'Shift cash declaration' : 'Declare missed shift',
      onClose: busy ? null : () => Navigator.of(context).pop(false),
      footer: AppGradientButton(
        label: widget.dutyOff ? 'Submit & Go Off Duty' : 'Submit Declaration',
        icon: Icons.verified_rounded,
        busy: busy,
        success: _submitted,
        busyLabel: 'Submitting…',
        successLabel: 'Declared',
        onTap: busy ? null : _submit,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter the physical cash you are handing over from this shift. Declarations log variance without changing customer balances.',
            style: TextStyle(
              fontSize: 13.5,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(color: ShodashaTheme.borderOf(context)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'System cash this shift',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
                Text(
                  _loadingPreview ? '…' : '₹$sysRs',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _cashController,
            enabled: !busy,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: 'Cash counted (₹)',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
              suffixIcon: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Chip(
                  backgroundColor: varianceBg,
                  label: Text(
                    varianceLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: varianceColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _noteController,
            enabled: !busy,
            maxLines: 2,
            maxLength: 200,
            decoration: InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'Explain variance if any',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.dangerInkOf(context),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
