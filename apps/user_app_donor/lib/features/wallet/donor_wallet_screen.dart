// Donor wallet: the real jar ledger (deposits, held jars, dues) plus the
// latest receipts. No invented balance and no top-up button — the backend has
// neither. Cached rows stay visible, marked stale, when a refresh fails.

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../household/household.dart';
import '../orders/orders_controller.dart';
import 'payment_history_screen.dart';
import 'wallet_controller.dart';
import 'widgets/wallet_spend_chart.dart';

class DonorWalletScreen extends StatefulWidget {
  const DonorWalletScreen({
    super.key,
    required this.api,
    this.household,
    required this.onOpenSubscriptions,
    this.onSignIn,
    this.refreshTick = 0,
  });

  final ApiClient api;
  final HouseholdController? household;
  final VoidCallback onOpenSubscriptions;
  final VoidCallback? onSignIn;
  final int refreshTick;

  @override
  State<DonorWalletScreen> createState() => _DonorWalletScreenState();
}

class _DonorWalletScreenState extends State<DonorWalletScreen> {
  late final WalletController _controller = WalletController(api: widget.api);
  List<PaymentRecord> _payments = const [];
  List<DailySpendPoint> _chartSeries = const [];
  String? _selectedChartDate;
  bool _paymentsLoading = true;
  String? _paymentsError;
  bool _pushing = false;
  bool _settlingJars = false;

  @override
  void initState() {
    super.initState();
    if (widget.api.hasToken) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void didUpdateWidget(covariant DonorWalletScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick && widget.api.hasToken) {
      _load();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!widget.api.hasToken) return;
    if (!(widget.household?.state.canAccessWallet ?? true)) return;
    await Future.wait([_controller.load(), _loadPayments(), _loadSummary()]);
  }

  Future<void> _loadSummary() async {
    try {
      final res = await widget.api.orderSummary(days: 30);
      final parsed = CustomerOrderSummary.fromApi(res);
      if (!mounted) return;
      setState(() => _chartSeries = parsed.dailySeries);
    } catch (_) {
      // Fallback for older Workers or test stubs: build series from delivered orders.
      try {
        final page = await widget.api.listOrders(limit: 50);
        final raw = page['data'] is List ? page['data'] as List : const [];
        final orders = [
          for (final item in raw)
            if (item is Map) orderFromApi(Map<String, dynamic>.from(item)),
        ];
        final built = buildSummaryFromOrders(orders, days: 30);
        if (!mounted) return;
        setState(() => _chartSeries = built.dailySeries);
      } catch (_) {}
    }
  }

  Future<void> _loadPayments() async {
    if (!mounted) return;
    setState(() {
      _paymentsLoading = true;
      _paymentsError = null;
    });
    try {
      final rows = await widget.api.listUserPayments(limit: 20);
      if (!mounted) return;
      setState(() {
        _payments = [
          for (final row in rows)
            if (row is Map<String, dynamic>) PaymentRecord.fromApi(row),
        ];
        _paymentsLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _paymentsError = e.isOffline
            ? 'No internet — showing the receipts already loaded.'
            : e.isServerError
            ? 'Server problem — showing the receipts already loaded.'
            : 'Could not refresh receipts.';
        _paymentsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _paymentsError = 'Could not refresh receipts.';
        _paymentsLoading = false;
      });
    }
  }

  Future<void> _openPayments() async {
    if (_pushing) return;
    _pushing = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PaymentHistoryScreen(api: widget.api),
        ),
      );
    } finally {
      _pushing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                SkyWaterPageHeader(
                  title: 'Wallet',
                  trailing: !widget.api.hasToken
                      ? null
                      : ListenableBuilder(
                          listenable: _controller,
                          builder: (context, _) => WaterBubbleIconButton(
                            icon: Icons.refresh_rounded,
                            tooltip: 'Refresh wallet',
                            onPressed: _controller.isRefreshing ? null : _load,
                          ),
                        ),
                ),
                Expanded(
                  child: !(widget.household?.state.canAccessWallet ?? true)
                      ? Padding(
                          padding: const EdgeInsets.all(AppGrid.page),
                          child: ListView(
                            children: [
                              CapabilityLockedBanner(
                                title: 'Head-only wallet',
                                message: householdStrings['walletLocked']!,
                                roleLabel:
                                    widget.household!.state.role.displayLabel,
                              ),
                            ],
                          ),
                        )
                      : !widget.api.hasToken
                      ? ListView(
                          padding: EdgeInsets.fromLTRB(
                            AppGrid.page,
                            AppGrid.x1,
                            AppGrid.page,
                            MediaQuery.viewPaddingOf(context).bottom + 92,
                          ),
                          children: [
                            LayeredGlassSurface(
                              padding: const EdgeInsets.all(AppGrid.x2),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  HeroMetricBlock(
                                    eyebrow: 'Jar security deposit',
                                    value: '₹0',
                                    unit: 'upfront',
                                    subtitle:
                                        'Zero upfront jar deposit. Pay only ₹650 if a jar is damaged or lost, and earn ₹30 credit per friend referral.',
                                  ),
                                  const SizedBox(height: AppGrid.x3),
                                  if (widget.onSignIn != null)
                                    AppButton(
                                      label: 'Sign in to view your wallet',
                                      kind: AppButtonKind.primary,
                                      onPressed: widget.onSignIn,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListenableBuilder(
                          listenable: _controller,
                          builder: (context, _) {
                            final c = _controller;
                            final ledger = c.ledger;
                            if (c.status == WalletStatus.loading &&
                                ledger == null) {
                              return ListView(
                                padding: const EdgeInsets.fromLTRB(
                                  AppGrid.page,
                                  0,
                                  AppGrid.page,
                                  AppGrid.x3,
                                ),
                                children: [
                                  AppStateView.loading(
                                    lines: 4,
                                    message: 'Loading your jar ledger',
                                  ),
                                ],
                              );
                            }
                            if (c.status == WalletStatus.error &&
                                ledger == null) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppGrid.page,
                                ),
                                child: AppStateView.error(
                                  isNetwork: c.isOffline,
                                  title: c.isOffline
                                      ? null
                                      : 'Could not load your wallet',
                                  message: c.errorMessage,
                                  onRetry: _load,
                                ),
                              );
                            }
                            return RefreshIndicator(
                              color: ShodashaTheme.blue,
                              onRefresh: _load,
                              child: Scrollbar(
                                child: ListView(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: EdgeInsets.fromLTRB(
                                    AppGrid.page,
                                    0,
                                    AppGrid.page,
                                    MediaQuery.viewPaddingOf(context).bottom +
                                        92,
                                  ),
                                  children: [
                                    if (c.isOffline)
                                      AppBanner.offline(
                                        message: 'Showing the ledger from your last successful refresh.',
                                        onRetry: _load,
                                      )
                                    else if (c.isStale)
                                      AppBanner.stale(
                                        message: c.isServerError
                                            ? 'Server problem — showing your last ledger.'
                                            : 'Could not refresh — showing your last ledger.',
                                        onRetry: _load,
                                      ),
                                    if (ledger != null) ...[
                                      if (c.isOffline || c.isStale)
                                        const SizedBox(height: AppSpacing.sm),
                                      if (ledger.duesPaise > 0) ...[
                                        _duesCard(ledger),
                                        const SizedBox(height: AppSpacing.md),
                                      ],
                                      if (ledger.recentReceipt != null) ...[
                                        _recentCashReceiptCard(
                                          ledger.recentReceipt!,
                                        ),
                                        const SizedBox(height: AppSpacing.md),
                                      ],
                                      _ledgerBody(ledger),
                                      if (_chartSeries.isNotEmpty) ...[
                                        const SizedBox(height: AppSpacing.md),
                                        WalletSpendChart(
                                          series: _chartSeries,
                                          selectedDate: _selectedChartDate,
                                          onSelectDate: (d) => setState(
                                            () => _selectedChartDate = d,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: AppSpacing.md),
                                      ..._buildRecentReceiptsSection(),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _settleHeldJars(LedgerSnapshot ledger) async {
    if (_settlingJars || ledger.heldJars <= 0) return;
    final ok = await showConfirmSheet(
      context: context,
      title: 'Settle unreturned jars?',
      message:
          'This clears ${ledger.heldJars} held ${ledger.heldJars == 1 ? 'jar' : 'jars'} '
          'and adds the unreturned jar charge to your dues so you can pay via cash pickup.',
      confirmLabel: 'Settle & add to dues',
      cancelLabel: 'Keep held jars',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _settlingJars = true);
    try {
      final exitId = 'wallet_${DateTime.now().millisecondsSinceEpoch}';
      await widget.api.settleLostJars(exitId: exitId);
      if (!mounted) return;
      showAppToast(
        context,
        'Unreturned jar balance added to dues',
        tone: AppToastTone.success,
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        friendlyErrorText(e, fallback: 'Could not settle jar balance'),
        tone: AppToastTone.error,
      );
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        'Could not settle jar balance',
        tone: AppToastTone.error,
      );
    } finally {
      if (mounted) setState(() => _settlingJars = false);
    }
  }

  Widget _ledgerBody(LedgerSnapshot ledger) {
    if (ledger.isEmpty) {
      return AppStateView.empty(
        icon: Icons.water_drop_outlined,
        title: 'No jars with you yet',
        message:
            'When your first 20L jar is delivered, its refundable deposit and '
            'any dues will appear here.',
      );
    }
    final hasDeposit =
        ledger.depositPaidPaise > 0 || ledger.depositHeldPaise > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(AppGrid.x2),
          decoration: BoxDecoration(
            color: ShodashaTheme.blue,
            borderRadius: BorderRadius.circular(AppGrid.rCard),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hasDeposit ? 'Refundable deposit' : 'Empty jars with you',
                      style: TextStyle(
                        color: ShodashaTheme.surface,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    hasDeposit
                        ? Icons.account_balance_wallet_outlined
                        : Icons.water_drop_outlined,
                    color: Colors.white.withValues(alpha: 0.85),
                    size: 22,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              DewFlow(
                value: hasDeposit ? ledger.depositHeldPaise : ledger.heldJars,
                format: (v) => hasDeposit
                    ? formatInr(v.toInt())
                    : '$v ${v == 1 ? 'jar' : 'jars'}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                hasDeposit
                    ? 'Refunded after your jars are collected.'
                    : '20L reusable jars currently at your doorstep.',
                style: TextStyle(color: ShodashaTheme.surface, fontSize: 12),
              ),
              if (hasDeposit) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  ),
                  child: Text(
                    '${ledger.heldJars} '
                    '${ledger.heldJars == 1 ? 'jar' : 'jars'} with you',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (hasDeposit ||
            ledger.heldJars > 0 ||
            ledger.duesPaise > 0 ||
            ledger.advancePaise > 0 ||
            ledger.referralCount > 0 ||
            ledger.isOffice ||
            ledger.monthlyDueDate != null) ...[
          const SizedBox(height: AppGrid.x1),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        hasDeposit ? 'Deposit details' : 'Account summary',
                        style: ShodashaType.microOf(context).copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                    ),
                    if (ledger.isOffice)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.softBlueTintOf(context),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Office · ${ledger.dailyJarLimit}/day',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.blueAccentOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                if (hasDeposit)
                  _row('Deposit paid', formatInr(ledger.depositPaidPaise)),
                if (ledger.depositRefundedPaise > 0)
                  _row(
                    'Deposit refunded',
                    formatInr(ledger.depositRefundedPaise),
                  ),
                _row(
                  ledger.monthlyDueDate != null
                      ? 'Running monthly bill'
                      : 'Outstanding dues',
                  formatInr(ledger.duesPaise),
                  emphasis: ledger.duesPaise > 0,
                ),
                if (ledger.monthlyDueDate != null)
                  _row(
                    'Monthly due date',
                    ledger.monthlyDueDate!,
                    emphasis: ledger.isOverdue,
                  ),
                if (ledger.advancePaise > 0)
                  _row('Advance credit', formatInr(ledger.advancePaise)),
                if (ledger.referralCount > 0)
                  _row(
                    'Referral rewards (${ledger.referralCount})',
                    formatInr(ledger.referralCreditsPaise),
                  ),
                if (ledger.isOverdue && ledger.duesPaise > 0) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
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
                    child: Text(
                      'Bill due date ${ledger.monthlyDueDate} passed. Deliveries continue normally — tap Pay dues below to schedule cash collection.',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.warningInkOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (ledger.heldJars > 0) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label:
                        'Can\'t return ${ledger.heldJars} ${ledger.heldJars == 1 ? 'jar' : 'jars'}? Settle jar balance',
                    kind: AppButtonKind.secondary,
                    busy: _settlingJars,
                    busyLabel: 'Settling…',
                    onPressed: _settlingJars
                        ? null
                        : () => _settleHeldJars(ledger),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _duesCard(LedgerSnapshot ledger) {
    final duesPaise = ledger.duesPaise;
    final req = ledger.activeRequest;
    final busy = _controller.isRequestingPickup;
    return LayeredGlassSurface(
      borderRadius: AppGrid.rCard,
      accentGlow: true,
      padding: const EdgeInsets.all(AppGrid.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const LiquidGlassIcon(
                icon: Icons.payments_outlined,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: AppGrid.x1),
              Expanded(
                child: Text(
                  '${formatInr(duesPaise)} pending cash dues',
                  style: ShodashaType.bodyBoldOf(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppGrid.x1),
            if (req != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.successTintOf(context),
                  border: Border.all(
                    color: ShodashaTheme.successInkOf(
                      context,
                    ).withValues(alpha: 0.35),
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: ShodashaTheme.successInkOf(context),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Rider notified for ${formatInr(req.requestedAmountPaise)} cash pickup',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.successInkOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Share this 4-digit code with your rider when paying cash:',
                            style: TextStyle(
                              fontSize: 12,
                              color: ShodashaTheme.inkSecondaryOf(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: ShodashaTheme.surfaceElevatedOf(context),
                            border: Border.all(
                              color: ShodashaTheme.successInkOf(
                                context,
                              ).withValues(alpha: 0.45),
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            req.verificationCode.split('').join(' '),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2,
                              color: ShodashaTheme.inkOf(context),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final ok = await _controller.cancelDuesPickup(req.id);
                          if (mounted &&
                              !ok &&
                              _controller.pickupError != null) {
                            showAppToast(
                              context,
                              _controller.pickupError!,
                              tone: AppToastTone.error,
                            );
                          }
                        },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                  child: const Text('Cancel pickup request'),
                ),
              ),
            ] else ...[
              Text(
                'Notify your delivery rider to collect cash dues at your doorstep. '
                'You will get a 4-digit settlement code to confirm cash payment.',
                style: ShodashaType.microOf(context).copyWith(height: 1.4),
              ),
              if (_controller.pickupError != null) ...[
                const SizedBox(height: AppGrid.x1),
                Text(
                  _controller.pickupError!,
                  style: ShodashaType.microOf(context).copyWith(
                    color: ShodashaTheme.dangerInkOf(context),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: AppGrid.x1),
              AppGradientButton(
                label: 'Pay dues (${formatInr(duesPaise)} Cash Pickup)',
                pill: false,
                busy: busy,
                busyLabel: 'Notifying rider…',
                enabled: !busy,
                onTap: busy
                    ? null
                    : () async {
                        final ok = await _controller.requestDuesPickup();
                        if (!mounted) return;
                        if (!ok && _controller.pickupError != null) {
                          showAppToast(
                            context,
                            _controller.pickupError!,
                            tone: AppToastTone.error,
                          );
                        }
                      },
              ),
            ],
          ],
        ),
    );
  }

  Widget _recentCashReceiptCard(DuesCashReceipt rec) {
    final successInk = ShodashaTheme.successInkOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.successTintOf(context),
        border: Border.all(color: successInk.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(
            Icons.verified_outlined,
            color: successInk,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cash dues paid: ${formatInr(rec.amountPaise)}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: successInk,
                  ),
                ),
                Text(
                  'Collected by ${rec.collectorName}${rec.verifiedWithCode ? ' · Code verified' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: successInk,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool emphasis = false}) {
    return Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: emphasis
                    ? (ShodashaTheme.isDark(context)
                        ? const Color(0xFFF87171)
                        : ShodashaTheme.danger)
                    : ShodashaTheme.inkOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRecentReceiptsSection() {
    final filterDate = _selectedChartDate;
    final filtered = filterDate == null
        ? _payments.take(4).toList()
        : _payments.where((p) => _isoDay(p.dateIso) == filterDate).toList();

    return [
      SectionHeader(
        title: filterDate == null
            ? 'Recent receipts'
            : 'Receipts · $filterDate',
        trailing: filterDate != null
            ? TextButton(
                onPressed: () => setState(() => _selectedChartDate = null),
                child: const Text('Show all'),
              )
            : (_payments.isEmpty
                  ? null
                  : TextButton(
                      onPressed: _openPayments,
                      child: const Text('See all'),
                    )),
      ),
      if (_paymentsLoading && _payments.isEmpty)
        AppStateView.loading(lines: 2, message: 'Loading receipts')
      else if (_paymentsError != null)
        AppBanner.stale(message: _paymentsError!, onRetry: _loadPayments)
      else if (filtered.isEmpty)
        AppStateView.empty(
          icon: Icons.receipt_outlined,
          title: filterDate == null
              ? 'No receipts yet'
              : 'No separate receipt on $filterDate',
          message: filterDate == null
              ? 'Payments and deposit refunds will appear here after your first delivery.'
              : 'Cash-on-delivery orders paid at doorstep are tracked in the chart above.',
        )
      else
        ...filtered.map(_paymentTile),
    ];
  }

  static String? _isoDay(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    if (d == null) return null;
    final local = d.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  Widget _paymentTile(PaymentRecord p) {
    final date = _shortDate(p.dateIso);
    final isCredit = p.isRefund || (p.depositPaise > 0 && p.amountPaise == 0);
    final title = p.isRefund
        ? 'Deposit refund'
        : '${_methodLabel(p.method)} payment';
    final detail = [
      if (p.jarsCount > 0)
        '${p.jarsCount} ${p.jarsCount == 1 ? 'jar' : 'jars'}',
      ?date,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppCard(
        onTap: _openPayments,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isCredit
                    ? ShodashaTheme.successTintOf(context)
                    : ShodashaTheme.blueTintOf(context),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isCredit
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_outward_rounded,
                color: isCredit
                    ? ShodashaTheme.successInkOf(context)
                    : ShodashaTheme.blueAccentOf(context),
                size: 18,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              isCredit
                  ? '+${formatInr(p.amountPaise)}'
                  : formatInr(p.amountPaise),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: isCredit
                    ? ShodashaTheme.successInkOf(context)
                    : ShodashaTheme.inkOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String? _shortDate(String? iso) {
    final d = iso == null ? null : DateTime.tryParse(iso);
    if (d == null) return null;
    const months = kShortMonths;
    final local = d.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  static String _methodLabel(String method) {
    final m = method.trim();
    if (m.isEmpty) return 'Payment';
    if (m.toLowerCase() == 'upi') return 'UPI';
    if (m.toLowerCase() == 'cod') return 'Cash';
    return m[0].toUpperCase() + m.substring(1);
  }
}
