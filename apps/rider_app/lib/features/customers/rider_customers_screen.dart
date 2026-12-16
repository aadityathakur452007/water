import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart' show newIdempotencyKey;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';

enum _RiderCustFilter { all, vendor, app, subscribed }

class RiderCustomersScreen extends StatefulWidget {
  const RiderCustomersScreen({
    super.key,
    required this.api,
    required this.dutyStatus,
    required this.onSyncedAction,
  });

  final ApiClient api;
  final String dutyStatus;
  final Future<void> Function({bool silent}) onSyncedAction;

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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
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
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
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
      showAppToast(
        context,
        'Switch On Duty in Shift tab before logging deliveries.',
        tone: AppToastTone.info,
      );
      return;
    }

    final isGuest = customer == null;
    final labelCtrl = TextEditingController(
      text: isGuest ? '' : (customer['customer_name'] ?? '').toString(),
    );
    var sku = 'refill_20l';
    var qty = 1;
    var empties = 0;
    var pmode = 'cash';
    var busy = false;
    String? sheetError;
    final sheetIdemKey = newIdempotencyKey();

    final refillP = (customer?['refill_paise'] as num?)?.toInt() ?? 2800;
    final containerP = (customer?['container_paise'] as num?)?.toInt() ?? 3000;
    final held = (customer?['held'] as num?)?.toInt() ?? 0;

    await showAppSheet<void>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final unitPaise = sku == 'container_20l' ? containerP : refillP;
          final totalRs = (qty * unitPaise) ~/ 100;
          return AppSheet(
            title: isGuest
                ? 'Guest / Walk-in Delivery'
                : 'Quick Deliver · ${customer['customer_name']}',
            onClose: () => Navigator.of(sCtx).pop(),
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
                    customer['is_offline_customer'] == true
                        ? 'Vendor-added customer · No OTP needed · $held jars held'
                        : 'Shodasha customer · Extra jar delivery · $held jars held',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'refill_20l', label: Text('20L Refill')),
                    ButtonSegment(value: 'container_20l', label: Text('With Jar')),
                  ],
                  selected: {sku},
                  onSelectionChanged: (v) => setS(() => sku = v.first),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Full jars given',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      onPressed: qty > 1 ? () => setS(() => qty--) : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text(
                      '$qty',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setS(() => qty++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Empties returned',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      onPressed: empties > 0 ? () => setS(() => empties--) : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text(
                      '$empties',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setS(() => empties++),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cash', label: Text('Cash')),
                    ButtonSegment(value: 'upi', label: Text('UPI')),
                    ButtonSegment(value: 'udhaar', label: Text('Udhaar')),
                  ],
                  selected: {pmode},
                  onSelectionChanged: (v) => setS(() {
                    pmode = v.first;
                    sheetError = null;
                  }),
                ),
                if (sheetError != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    sheetError!,
                    style: const TextStyle(
                      color: ShodashaTheme.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: pmode == 'udhaar'
                      ? 'Record Udhaar · ₹$totalRs'
                      : 'Confirm Delivery · ₹$totalRs',
                  kind: AppButtonKind.primary,
                  busy: busy,
                  onPressed: busy
                      ? null
                      : () async {
                          final lbl = labelCtrl.text.trim();
                          if (isGuest && pmode == 'udhaar' && lbl.length < 2) {
                            setS(() => sheetError = 'Enter guest name for Udhaar credit');
                            return;
                          }
                          setS(() {
                            busy = true;
                            sheetError = null;
                          });
                          try {
                            await widget.api.recordCounterSale(
                              saleKind: isGuest ? 'guest_order' : 'extra_jars',
                              customerId: customer?['customer_id']?.toString(),
                              customerLabel: isGuest
                                  ? (lbl.isEmpty ? 'Walk-in guest' : lbl)
                                  : (customer['customer_name'] ?? '').toString(),
                              sku: sku,
                              qty: qty,
                              emptiesReturned: empties,
                              unitPaise: unitPaise,
                              paymentMode: pmode,
                              idempotencyKey: sheetIdemKey,
                            );
                            if (sCtx.mounted) Navigator.of(sCtx).pop();
                            if (mounted) {
                              HapticFeedback.mediumImpact();
                              showAppToast(
                                context,
                                'Synced with vendor ledger',
                                tone: AppToastTone.success,
                              );
                            }
                            await _load();
                            await widget.onSyncedAction(silent: true);
                          } on ApiException catch (e) {
                            if (sCtx.mounted) {
                              setS(() {
                                busy = false;
                                sheetError = e.message;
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
          );
        },
      ),
    );
    labelCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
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
                              fillColor: ShodashaTheme.surface,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: ShodashaTheme.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: ShodashaTheme.border),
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
                                          children: const [
                                            Padding(
                                              padding: EdgeInsets.all(32),
                                              child: Text(
                                                'No matching customers',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(color: ShodashaTheme.muted),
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
        color: ShodashaTheme.surface,
        border: Border.all(color: ShodashaTheme.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    if (phone.isNotEmpty)
                      Text(
                        phone,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ShodashaTheme.muted,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
              if (phone.isNotEmpty)
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: 'Call customer',
                  icon: const Icon(Icons.call_rounded, size: 18, color: ShodashaTheme.blueDark),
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
              style: const TextStyle(fontSize: 12.5, color: ShodashaTheme.inkSecondary),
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
                  color: isVendor ? ShodashaTheme.blueDark : ShodashaTheme.muted,
                ),
              ),
              if (subStatus == 'active')
                Text(
                  'Plan active (${c['subscription_qty'] ?? 1} jars)',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: ShodashaTheme.successDark,
                  ),
                ),
              Text(
                'Held $held',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: ShodashaTheme.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (duesPaise > 0)
                Text(
                  '₹${duesPaise ~/ 100} due',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.warning,
                    fontFeatures: [FontFeature.tabularFigures()],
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
        ],
      ),
    );
  }
}
