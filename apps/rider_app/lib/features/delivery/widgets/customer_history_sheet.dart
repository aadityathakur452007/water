import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show WhatsAppReceipt, formatInr, friendlyErrorText;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';

/// Opens WhatsApp confirmation with rider's own phone number included.
Future<void> launchRiderDeliveryWhatsApp(
  BuildContext context, {
  required Map<String, dynamic> stop,
  required ApiClient api,
  int? cashPaise,
  int? emptiesReturned,
  String? deliveredTimeLabel,
}) async {
  final custPhone = stop['customer_phone']?.toString() ?? '';
  final custName = stop['customer_name']?.toString() ?? 'Customer';
  final qty = (stop['quantity'] as num?)?.toInt() ?? 1;
  final cash = cashPaise ??
      (stop['cash_collected'] as num?)?.toInt() ??
      0;
  final empties = emptiesReturned ?? 0;
  final riderName = api.riderUser?['name']?.toString() ?? 'Rider';
  final riderPhone = api.riderUser?['phone']?.toString() ?? '';

  final msg = WhatsAppReceipt.buildDeliveryMessage(
    customerName: custName,
    fullsDelivered: qty,
    emptiesReturned: empties,
    cashCollectedPaise: cash,
    senderRoleLabel: 'Rider',
    senderName: riderName,
    senderPhone: riderPhone,
    deliveredTimeLabel: deliveredTimeLabel,
  );
  final uri = WhatsAppReceipt.buildUri(customerPhone: custPhone, message: msg);
  if (uri == null) {
    if (context.mounted) {
      showAppToast(
        context,
        'Customer mobile number unavailable for WhatsApp.',
        tone: AppToastTone.info,
      );
    }
    return;
  }
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      await Clipboard.setData(ClipboardData(text: msg));
      if (context.mounted) {
        showAppToast(
          context,
          'WhatsApp unavailable — delivery message copied.',
          tone: AppToastTone.info,
        );
      }
    }
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: msg));
    if (context.mounted) {
      showAppToast(
        context,
        'WhatsApp unavailable — delivery message copied.',
        tone: AppToastTone.info,
      );
    }
  }
}

/// Formats UTC ISO timestamp to IST `HH:mm AM/PM` without external tz deps.
String formatIstTimeLabel(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '';
  final parsed = DateTime.tryParse(iso.trim());
  if (parsed == null) return '';
  final ist = parsed.toUtc().add(const Duration(hours: 5, minutes: 30));
  final h24 = ist.hour;
  final period = h24 >= 12 ? 'PM' : 'AM';
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mm = ist.minute.toString().padLeft(2, '0');
  return '$h12:$mm $period';
}

Future<void> showRiderCustomerHistorySheet(
  BuildContext context, {
  required ApiClient api,
  required Map<String, dynamic> stop,
  required Future<void> Function(Map<String, dynamic> stop) onDeliver,
  required Future<void> Function(Map<String, dynamic> stop) onNavigate,
  required Future<void> Function(String phone) onCall,
  VoidCallback? onPinUpdated,
}) async {
  await showAppSheet<void>(
    context: context,
    builder: (_) => _RiderCustomerHistorySheet(
      api: api,
      stop: stop,
      onDeliver: onDeliver,
      onNavigate: onNavigate,
      onCall: onCall,
      onPinUpdated: onPinUpdated,
    ),
  );
}

class _RiderCustomerHistorySheet extends StatefulWidget {
  const _RiderCustomerHistorySheet({
    required this.api,
    required this.stop,
    required this.onDeliver,
    required this.onNavigate,
    required this.onCall,
    this.onPinUpdated,
  });

  final ApiClient api;
  final Map<String, dynamic> stop;
  final Future<void> Function(Map<String, dynamic> stop) onDeliver;
  final Future<void> Function(Map<String, dynamic> stop) onNavigate;
  final Future<void> Function(String phone) onCall;
  final VoidCallback? onPinUpdated;

  @override
  State<_RiderCustomerHistorySheet> createState() =>
      _RiderCustomerHistorySheetState();
}

class _RiderCustomerHistorySheetState
    extends State<_RiderCustomerHistorySheet> {
  bool _loading = true;
  bool _pinBusy = false;
  String? _error;
  Map<String, dynamic>? _data;

  String get _customerId => widget.stop['customer_id']?.toString() ?? '';
  String get _stopId => widget.stop['id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_customerId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Guest stop — no saved customer history.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.getCustomerHistory(_customerId);
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyErrorText(e, fallback: 'Could not load history');
        _loading = false;
      });
    }
  }

  Future<void> _capturePinHere() async {
    if (_pinBusy || _stopId.isEmpty) return;
    setState(() => _pinBusy = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          showAppToast(
            context,
            'Location permission needed to capture doorstep pin.',
            tone: AppToastTone.info,
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      await widget.api.updateStopPin(
        stopId: _stopId,
        lat: pos.latitude,
        lng: pos.longitude,
      );
      if (!mounted) return;
      showAppToast(
        context,
        'Doorstep pin updated (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})',
        tone: AppToastTone.success,
      );
      widget.onPinUpdated?.call();
      unawaited(_load());
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          friendlyErrorText(e, fallback: 'Could not update pin'),
          tone: AppToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _pinBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cust = (_data?['customer'] as Map?) ?? const {};
    final ledger = (_data?['ledger'] as Map?) ?? const {};
    final sub = _data?['subscription'] as Map?;
    final orders = (_data?['orders'] as List?) ?? const [];

    final name =
        cust['name']?.toString() ??
        widget.stop['customer_name']?.toString() ??
        'Customer';
    final phone =
        cust['phone']?.toString() ??
        widget.stop['customer_phone']?.toString() ??
        '';
    final addrMap = (widget.stop['address'] as Map?) ?? const {};
    final address =
        cust['address']?.toString() ??
        addrMap['formatted']?.toString() ??
        'Delivery address';
    final hasPin =
        (cust['lat'] != null && cust['lng'] != null) ||
        (widget.stop['lat'] != null && widget.stop['lng'] != null);
    final held = (ledger['held'] as num?)?.toInt() ??
        (widget.stop['jars_held'] as num?)?.toInt() ??
        0;
    final dues = (ledger['dues'] as num?)?.toInt() ?? 0;
    final isPending = widget.stop['status'] == 'pending';
    final isDone = widget.stop['status'] == 'done';
    final deliveredAt = formatIstTimeLabel(widget.stop['synced_at']?.toString());

    return AppSheet(
      title: name,
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            address,
            style: ShodashaType.micro.copyWith(
              color: ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              phone,
              style: ShodashaType.micro.copyWith(
                color: ShodashaTheme.mutedOf(context),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ChipPill(
                label: '$held jars held',
                bg: ShodashaTheme.blueTintOf(context),
                fg: ShodashaTheme.blueAccentOf(context),
              ),
              _ChipPill(
                label: 'Dues: ${formatInr(dues)}',
                bg: dues > 0
                    ? ShodashaTheme.warningTintOf(context)
                    : ShodashaTheme.successTintOf(context),
                fg: dues > 0
                    ? ShodashaTheme.warningInkOf(context)
                    : ShodashaTheme.successInkOf(context),
              ),
              if (sub != null)
                _ChipPill(
                  label:
                      '${sub['schedule_type'] ?? 'plan'} · ${sub['status'] ?? 'active'}',
                  bg: ShodashaTheme.surfaceElevatedOf(context),
                  fg: ShodashaTheme.inkOf(context),
                ),
              _ChipPill(
                label: hasPin ? 'Exact pin saved' : 'Pin missing',
                bg: hasPin
                    ? ShodashaTheme.successTintOf(context)
                    : ShodashaTheme.warningTintOf(context),
                fg: hasPin
                    ? ShodashaTheme.successInkOf(context)
                    : ShodashaTheme.warningInkOf(context),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (phone.isNotEmpty)
                AppButton(
                  label: 'Call',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.call_rounded,
                  onPressed: () => unawaited(widget.onCall(phone)),
                ),
              if (phone.isNotEmpty && isDone)
                AppButton(
                  label: 'WhatsApp Receipt',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.chat_rounded,
                  onPressed: () => unawaited(
                    launchRiderDeliveryWhatsApp(
                      context,
                      stop: widget.stop,
                      api: widget.api,
                      deliveredTimeLabel: deliveredAt,
                    ),
                  ),
                ),
              if (isPending) ...[
                AppButton(
                  label: 'Map',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.navigation_rounded,
                  onPressed: () {
                    Navigator.of(context).pop();
                    unawaited(widget.onNavigate(widget.stop));
                  },
                ),
                AppButton(
                  label: _pinBusy
                      ? 'Pinning…'
                      : (hasPin ? 'Update pin' : 'Set GPS pin'),
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.add_location_alt_outlined,
                  onPressed: _pinBusy ? null : _capturePinHere,
                ),
              ],
            ],
          ),
          if (isPending) ...[
            const SizedBox(height: 12),
            AppGradientButton(
              label: 'Deliver / Cancel Stop',
              icon: Icons.verified_rounded,
              onTap: () {
                Navigator.of(context).pop();
                unawaited(widget.onDeliver(widget.stop));
              },
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Order History',
            style: ShodashaType.bodyBoldOf(context),
          ),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: ShimmerSkeleton(height: 64),
            )
          else if (_error != null)
            Text(
              _error!,
              style: TextStyle(
                fontSize: 13,
                color: ShodashaTheme.mutedOf(context),
              ),
            )
          else if (orders.isEmpty)
            Text(
              'No past orders recorded yet.',
              style: TextStyle(
                fontSize: 13,
                color: ShodashaTheme.mutedOf(context),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final o = orders[i] as Map;
                  final st = o['status']?.toString() ?? 'pending';
                  final dt = o['date']?.toString() ?? '';
                  final delivTime = formatIstTimeLabel(
                    o['delivered_at']?.toString(),
                  );
                  final qty = (o['qty'] as num?)?.toInt() ?? 1;
                  final total = (o['total_paise'] as num?)?.toInt() ?? 0;
                  final rName = o['rider_name']?.toString() ?? '';
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.surfaceElevatedOf(context),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: ShodashaTheme.borderOf(context)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          st == 'delivered' || st == 'done'
                              ? Icons.check_circle_rounded
                              : st == 'cancelled' || st == 'failed'
                              ? Icons.cancel_rounded
                              : Icons.schedule_rounded,
                          size: 18,
                          color: st == 'delivered' || st == 'done'
                              ? ShodashaTheme.successInkOf(context)
                              : st == 'cancelled' || st == 'failed'
                              ? ShodashaTheme.dangerInkOf(context)
                              : ShodashaTheme.blueAccentOf(context),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$dt${delivTime.isNotEmpty ? ' · $delivTime' : ''} · $qty × 20L',
                                style: ShodashaType.bodyBoldOf(context).copyWith(
                                  fontSize: 13,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              Text(
                                '${st.toUpperCase()}${rName.isNotEmpty ? ' · by $rName' : ''}',
                                style: ShodashaType.micro.copyWith(
                                  color: ShodashaTheme.mutedOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          formatInr(total),
                          style: ShodashaType.bodyBoldOf(context).copyWith(
                            fontSize: 13,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ChipPill extends StatelessWidget {
  const _ChipPill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
