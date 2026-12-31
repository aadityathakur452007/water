import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show newIdempotencyKey, friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../delivery/widgets/pod_sheet.dart';

enum _RiderCustFilter { all, vendor, app, subscribed }

class RiderCustomersScreen extends StatefulWidget {
  const RiderCustomersScreen({
    super.key,
    required this.api,
    required this.dutyStatus,
    required this.onSyncedAction,
    this.onOpenShift,
  });

  final ApiClient api;
  final String dutyStatus;
  final Future<void> Function({bool silent}) onSyncedAction;
  final VoidCallback? onOpenShift;

  @override
  State<RiderCustomersScreen> createState() => _RiderCustomersScreenState();
}

class _RiderCustomersScreenState extends State<RiderCustomersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _customers = const [];
  _RiderCustFilter _filter = _RiderCustFilter.all;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent || _customers.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final raw = await widget.api.getVendorCustomers();
      final list = (raw['customers'] as List?) ?? const [];
      if (!mounted) return;
      setState(() {
        _customers = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!silent || _customers.isEmpty) {
          _error = friendlyErrorText(e);
        }
      });
    }
  }

  List<Map<String, dynamic>> get _visible {
    Iterable<Map<String, dynamic>> items = _customers;
    switch (_filter) {
      case _RiderCustFilter.vendor:
        items = items.where(
          (c) =>
              c['is_vendor_created'] == true ||
              c['created_via'] == 'vendor' ||
              c['is_offline_customer'] == true,
        );
      case _RiderCustFilter.app:
        items = items.where(
          (c) =>
              c['is_vendor_created'] != true &&
              c['created_via'] != 'vendor' &&
              c['is_offline_customer'] != true,
        );
      case _RiderCustFilter.subscribed:
        items = items.where((c) => c['subscription_status'] == 'active');
      case _RiderCustFilter.all:
        break;
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      items = items.where((c) {
        final name = (c['customer_name'] ?? '').toString().toLowerCase();
        final phone = (c['customer_phone'] ?? '').toString().toLowerCase();
        return name.contains(q) || phone.contains(q);
      });
    }
    return items.toList(growable: false);
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return;
    final dial = digits.length == 10 ? '+91$digits' : '+$digits';
    final uri = Uri.parse('tel:$dial');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _openQuickDeliver({Map<String, dynamic>? customer}) async {
    if (widget.dutyStatus != 'on_duty') {
      if (widget.onOpenShift != null) {
        widget.onOpenShift!();
      } else {
        showAppToast(
          context,
          'Off duty. Turn on duty in Shift.',
          tone: AppToastTone.info,
        );
      }
      return;
    }

    final isGuest = customer == null;
    final requiresOtp = !isGuest && customer['is_offline_customer'] != true;
    final labelCtrl = TextEditingController(
      text: isGuest ? '' : (customer['customer_name'] ?? '').toString(),
    );
    const sku = 'container_20l';
    const maxQuickJars = 5;
    var qty = 1;
    var busy = false;
    var succeeded = false;
    String? sheetError;
    final sheetIdemKey = newIdempotencyKey();

    final containerP = (customer?['container_paise'] as num?)?.toInt() ?? 0;
    final held = (customer?['held'] as num?)?.toInt() ?? 0;
    final duesPaise = (customer?['dues'] as num?)?.toInt() ?? 0;
    final cashCtrl = TextEditingController(
      text: containerP > 0 ? '${containerP ~/ 100}' : '',
    );
    var cashEdited = false;

    Map<String, dynamic>? createdOtpStop;

    await showAppSheet<void>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final unitPaise = containerP;
          final totalRs = (qty * unitPaise) ~/ 100;
          final duesRs = duesPaise ~/ 100;
          final maxCashRs = isGuest
              ? (totalRs > 0 ? totalRs : 9999)
              : (totalRs + duesRs + 500).clamp(0, 9999);
          final parsedCashRs = int.tryParse(cashCtrl.text.trim()) ?? 0;
          final cashOverLimit = !requiresOtp && parsedCashRs > maxCashRs;
          final totalSuffix = unitPaise > 0 ? ' · ₹$totalRs' : '';
          return PopScope(
            canPop: !busy && !succeeded,
            child: AppSheet(
            title: isGuest
                ? 'Guest / Walk-in Delivery'
                : 'Quick Deliver · ${customer['customer_name']}',
            onClose: (busy || succeeded) ? null : () => Navigator.of(sCtx).pop(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isGuest) ...[
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Guest / Shop name',
                      hintText: 'Walk-in or local event',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ] else ...[
                  Text(
                    requiresOtp
                        ? 'App customer · Delivery OTP confirmation shown in their User App · $held jars held'
                        : 'Vendor-added customer · No OTP needed · $held jars held',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ShodashaTheme.mutedOf(sCtx),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                const Text(
                  '20L Water Container (max 5 jars)',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Extra jars given',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: qty > 1
                          ? () => setS(() {
                                qty--;
                                if (!cashEdited && unitPaise > 0) {
                                  cashCtrl.text = '${(qty * unitPaise) ~/ 100}';
                                }
                              })
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text(
                      '$qty',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: qty < maxQuickJars
                          ? () => setS(() {
                                qty++;
                                if (!cashEdited && unitPaise > 0) {
                                  cashCtrl.text = '${(qty * unitPaise) ~/ 100}';
                                }
                              })
                          : null,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                if (!requiresOtp) ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: cashCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 4,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    onChanged: (_) {
                      cashEdited = true;
                      setS(() => sheetError = null);
                    },
                    decoration: InputDecoration(
                      labelText: 'Cash received (₹)',
                      prefixText: '₹ ',
                      helperText: isGuest
                          ? 'Collect exact amount (max ₹$maxCashRs)'
                          : 'Enter 0 for due; max ₹$maxCashRs (includes ₹500 advance cap)',
                      errorText: cashOverLimit
                          ? 'Cannot exceed ₹$maxCashRs'
                          : null,
                      counterText: '',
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
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: requiresOtp
                      ? 'Send OTP & Verify$totalSuffix'
                      : 'Confirm Delivery$totalSuffix',
                  kind: AppButtonKind.primary,
                  busy: busy,
                  success: succeeded,
                  busyLabel: requiresOtp ? 'Sending OTP…' : 'Recording…',
                  successLabel: requiresOtp ? 'OTP sent' : 'Recorded',
                  onPressed: busy || succeeded || cashOverLimit
                      ? null
                      : () async {
                          final lbl = labelCtrl.text.trim();
                          final cashRs = int.tryParse(cashCtrl.text.trim());
                          setS(() {
                            busy = true;
                            sheetError = null;
                          });
                          try {
                            if (requiresOtp) {
                              final res = await widget.api.createQuickOrder(
                                customerId: customer['customer_id'].toString(),
                                sku: sku,
                                qty: qty,
                                idempotencyKey: sheetIdemKey,
                              );
                              final rawStop = res['stop'];
                              if (rawStop is Map) {
                                createdOtpStop = Map<String, dynamic>.from(
                                  rawStop,
                                );
                              }
                              if (sCtx.mounted) {
                                setS(() {
                                  busy = false;
                                  succeeded = true;
                                });
                                Navigator.of(sCtx).pop();
                              }
                              return;
                            }
                            await widget.api.recordCounterSale(
                              saleKind: isGuest ? 'guest_order' : 'extra_jars',
                              customerId: customer?['customer_id']?.toString(),
                              customerLabel: isGuest
                                  ? (lbl.isEmpty ? 'Walk-in guest' : lbl)
                                  : (customer['customer_name'] ?? '').toString(),
                              sku: sku,
                              qty: qty,
                              emptiesReturned: 0,
                              unitPaise: unitPaise > 0 ? unitPaise : null,
                              paymentMode: 'cash',
                              collectedPaise: cashRs == null
                                  ? null
                                  : cashRs * 100,
                              idempotencyKey: sheetIdemKey,
                            );
                            if (sCtx.mounted) {
                              setS(() {
                                busy = false;
                                succeeded = true;
                              });
                            }
                            await Future<void>.delayed(
                              const Duration(milliseconds: 480),
                            );
                            if (sCtx.mounted) Navigator.of(sCtx).pop();
                            await _load(silent: true);
                            await widget.onSyncedAction(silent: true);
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
                                sheetError = 'Could not record delivery';
                              });
                            }
                          }
                        },
                ),
              ],
            ),
            ),
          );
        },
      ),
    );
    labelCtrl.dispose();
    cashCtrl.dispose();
    if (createdOtpStop != null && mounted) {
      await showAppSheet<void>(
        context: context,
        builder: (_) => PodSheet(
          stop: createdOtpStop!,
          api: widget.api,
          onSuccessDetail: (cashPaise, emptiesCollected) {
            showAppToast(
              context,
              cashPaise > 0
                  ? 'Delivered · ₹${cashPaise ~/ 100} cash · $emptiesCollected empties'
                  : 'Delivered · $emptiesCollected empties',
              tone: AppToastTone.success,
            );
          },
          onSuccess: () async {
            await _load(silent: true);
            await widget.onSyncedAction(silent: true);
          },
          onCancelled: () async {
            await _load(silent: true);
            await widget.onSyncedAction(silent: true);
          },
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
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
                      title: 'Vendor customers',
                      subtitle: '${_customers.length} synced · OTP-less offline ready',
                      trailing: BubbleIconGroup(
                        actions: [
                          BubbleIconAction(
                            icon: Icons.person_add_alt_1_outlined,
                            tooltip: 'Guest delivery',
                            onPressed: () => _openQuickDeliver(),
                          ),
                          BubbleIconAction(
                            icon: Icons.refresh_rounded,
                            tooltip: 'Sync customers',
                            onPressed: _loading ? null : _load,
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Column(
                        children: [
                          TextField(
                            controller: _searchCtrl,
                            onChanged: (v) => setState(() => _query = v.trim()),
                            decoration: InputDecoration(
                              hintText: 'Search name or phone',
                              prefixIcon: const Icon(Icons.search_rounded, size: 18),
                              isDense: true,
                              filled: true,
                              fillColor: ShodashaTheme.surfaceOf(context),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: ShodashaTheme.borderOf(context),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: ShodashaTheme.borderOf(context),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final opt in const [
                                  (_RiderCustFilter.all, 'All'),
                                  (_RiderCustFilter.vendor, 'Vendor (No OTP)'),
                                  (_RiderCustFilter.app, 'Shodasha App'),
                                  (_RiderCustFilter.subscribed, 'Monthly Plan'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(opt.$2),
                                      selected: _filter == opt.$1,
                                      onSelected: (_) => setState(() => _filter = opt.$1),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : _error != null
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(_error!),
                                        const SizedBox(height: 12),
                                        AppButton(
                                          label: 'Retry sync',
                                          expand: false,
                                          onPressed: _load,
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : RefreshIndicator(
                                  onRefresh: _load,
                                  child: visible.isEmpty
                                      ? ListView(
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.all(32),
                                              child: Text(
                                                'No matching customers',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  color: ShodashaTheme.mutedOf(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      : ListView.separated(
                                          padding: EdgeInsets.fromLTRB(
                                            20,
                                            4,
                                            20,
                                            64 +
                                                MediaQuery.viewPaddingOf(
                                                  context,
                                                ).bottom +
                                                24,
                                          ),
                                          itemCount: visible.length,
                                          separatorBuilder: (_, _) =>
                                              const SizedBox(height: 10),
                                          itemBuilder: (_, idx) =>
                                              _customerCard(visible[idx]),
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

  Widget _customerCard(Map<String, dynamic> c) {
    final name = (c['customer_name'] ?? 'Customer').toString();
    final phone = (c['customer_phone'] ?? '').toString();
    final isVendor = c['is_vendor_created'] == true || c['created_via'] == 'vendor';
    final isOffline = c['is_offline_customer'] == true;
    final subStatus = c['subscription_status']?.toString();
    final held = (c['held'] as num?)?.toInt() ?? 0;
    final duesPaise = (c['dues'] as num?)?.toInt() ?? 0;
    final addr = (c['address'] as Map?)?['formatted']?.toString() ?? '';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              if (phone.isNotEmpty)
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: 'Call customer',
                  icon: Icon(
                    Icons.call_rounded,
                    size: 18,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                  onPressed: () => _call(phone),
                ),
            ],
          ),
          if (addr.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              addr,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                isOffline
                    ? 'Vendor · No OTP'
                    : (isVendor ? 'Vendor Customer' : 'Shodasha App'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: isVendor
                      ? ShodashaTheme.blueAccentOf(context)
                      : ShodashaTheme.mutedOf(context),
                ),
              ),
              if (subStatus == 'active')
                Text(
                  'Plan active (${c['subscription_qty'] ?? 1} jars)',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ShodashaTheme.successInkOf(context),
                  ),
                ),
              Text(
                'Held $held',
                style: TextStyle(
                  fontSize: 11.5,
                  color: ShodashaTheme.mutedOf(context),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (duesPaise > 0)
                Text(
                  '₹${duesPaise ~/ 100} due',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.warningInkOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          AppButton(
            label: isOffline ? 'Quick Deliver (No OTP)' : 'Deliver Extra Jars',
            kind: AppButtonKind.secondary,
            onPressed: () => _openQuickDeliver(customer: c),
          ),
          if (held > 0) ...[
            const SizedBox(height: 8),
            AppButton(
              label: 'Collect Empties ($held)',
              kind: AppButtonKind.primary,
              onPressed: () => _openCollectEmpties(c),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openCollectEmpties(Map<String, dynamic> customer) async {
    if (widget.dutyStatus != 'on_duty') {
      if (widget.onOpenShift != null) {
        widget.onOpenShift!();
      } else {
        showAppToast(
          context,
          'Off duty. Turn on duty in Shift.',
          tone: AppToastTone.info,
        );
      }
      return;
    }
    final held = (customer['held'] as num?)?.toInt() ?? 0;
    if (held <= 0) return;

    var collected = held;
    var damaged = 0;
    var capsMissing = 0;
    var busy = false;
    var succeeded = false;
    String? sheetError;
    final sheetIdemKey = newIdempotencyKey();

    await showAppSheet<void>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final maxCaps = math.max(0, collected - damaged);
          if (capsMissing > maxCaps) capsMissing = maxCaps;
          return PopScope(
            canPop: !busy && !succeeded,
            child: AppSheet(
              title: 'Collect Empty Jars · ${customer['customer_name'] ?? 'Customer'}',
              onClose: (busy || succeeded) ? null : () => Navigator.of(sCtx).pop(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Currently held by customer: $held ${held == 1 ? 'jar' : 'jars'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ShodashaTheme.mutedOf(sCtx),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Empty jars collected',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && collected > 1
                            ? () => setS(() {
                                  collected--;
                                  if (damaged > collected) damaged = collected;
                                  final mc = math.max(0, collected - damaged);
                                  if (capsMissing > mc) capsMissing = mc;
                                })
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text(
                        '$collected',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && collected < held
                            ? () => setS(() => collected++)
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Damaged jars',
                              style: TextStyle(fontWeight: FontWeight.w500),
                            ),
                            Text(
                              '₹650/jar billed on damage',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: ShodashaTheme.mutedOf(sCtx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && damaged > 0
                            ? () => setS(() => damaged--)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text(
                        '$damaged',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && damaged < collected
                            ? () => setS(() {
                                  damaged++;
                                  final mc = math.max(0, collected - damaged);
                                  if (capsMissing > mc) capsMissing = mc;
                                })
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Caps missing',
                              style: TextStyle(fontWeight: FontWeight.w500),
                            ),
                            Text(
                              '₹3/cap on intact jars (max $maxCaps)',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: ShodashaTheme.mutedOf(sCtx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && capsMissing > 0
                            ? () => setS(() => capsMissing--)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text(
                        '$capsMissing',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: ShodashaTheme.minTarget,
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        onPressed: !busy && capsMissing < maxCaps
                            ? () => setS(() => capsMissing++)
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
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
                    label: 'Confirm Empty Collection',
                    kind: AppButtonKind.primary,
                    busy: busy,
                    success: succeeded,
                    busyLabel: 'Recording…',
                    successLabel: 'Collected',
                    onPressed: busy || succeeded
                        ? null
                        : () async {
                            setS(() {
                              busy = true;
                              sheetError = null;
                            });
                            try {
                              await widget.api.collectCustomerEmpties(
                                customerId: customer['customer_id'].toString(),
                                emptiesCollected: collected,
                                damagedEmpties: damaged,
                                capsMissing: capsMissing,
                                emptyCondition: damaged > 0 ? 'cracked' : null,
                                idempotencyKey: sheetIdemKey,
                              );
                              if (sCtx.mounted) {
                                setS(() {
                                  busy = false;
                                  succeeded = true;
                                });
                              }
                              await Future<void>.delayed(
                                const Duration(milliseconds: 480),
                              );
                              if (sCtx.mounted) Navigator.of(sCtx).pop();
                              await _load(silent: true);
                              await widget.onSyncedAction(silent: true);
                              if (mounted) {
                                showAppToast(
                                  context,
                                  'Collected $collected empty ${collected == 1 ? 'jar' : 'jars'}',
                                  tone: AppToastTone.success,
                                );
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
                                  sheetError = 'Could not record empty jar collection';
                                });
                              }
                            }
                          },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
