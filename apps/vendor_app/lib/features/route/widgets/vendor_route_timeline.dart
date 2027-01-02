import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show WhatsAppReceipt, friendlyErrorText, rupees;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';
import '../route_controller.dart';

String formatVendorIstTime(String? iso) {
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

Future<void> launchVendorDeliveryWhatsApp(
  BuildContext context, {
  required String customerName,
  required String customerPhone,
  required int fullsDelivered,
  required int emptiesReturned,
  required int cashCollectedPaise,
  required String senderName,
  required String senderPhone,
  String senderRoleLabel = 'Vendor',
  String? deliveredTimeLabel,
}) async {
  final msg = WhatsAppReceipt.buildDeliveryMessage(
    customerName: customerName,
    fullsDelivered: fullsDelivered,
    emptiesReturned: emptiesReturned,
    cashCollectedPaise: cashCollectedPaise,
    senderRoleLabel: senderRoleLabel,
    senderName: senderName,
    senderPhone: senderPhone,
    deliveredTimeLabel: deliveredTimeLabel,
  );
  final uri = WhatsAppReceipt.buildUri(
    customerPhone: customerPhone,
    message: msg,
  );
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
          'WhatsApp unavailable — message copied.',
          tone: AppToastTone.info,
        );
      }
    }
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: msg));
    if (context.mounted) {
      showAppToast(
        context,
        'WhatsApp unavailable — message copied.',
        tone: AppToastTone.info,
      );
    }
  }
}

class VendorRouteTimelineRow extends StatelessWidget {
  const VendorRouteTimelineRow({
    super.key,
    required this.stop,
    required this.timeLabel,
    required this.moneyLine,
    required this.isFirst,
    required this.isLast,
    required this.isNextActive,
    required this.greyed,
    required this.onTapStop,
    this.onNavigate,
    this.onWhatsApp,
  });

  final RouteStop stop;
  final String timeLabel;
  final String moneyLine;
  final bool isFirst;
  final bool isLast;
  final bool isNextActive;
  final bool greyed;
  final VoidCallback onTapStop;
  final VoidCallback? onNavigate;
  final VoidCallback? onWhatsApp;

  @override
  Widget build(BuildContext context) {
    const activeOrange = Color(0xFFF97316);
    final isDone = stop.isDone;
    final isCancelled = stop.isCancelled;
    final isFailed = stop.isFailed;
    final accent = isNextActive
        ? activeOrange
        : isDone
        ? ShodashaTheme.successInkOf(context)
        : (isCancelled || isFailed)
        ? ShodashaTheme.dangerInkOf(context)
        : ShodashaTheme.mutedOf(context);
    final lineMuted = ShodashaTheme.borderOf(context);

    return Opacity(
      opacity: greyed || isFailed || isCancelled ? 0.72 : 1.0,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 34,
              child: Column(
                children: [
                  if (!isFirst)
                    SizedBox(
                      width: 4,
                      height: 8,
                      child: CustomPaint(
                        painter: _VendorTrackPainter(
                          color: isDone || isNextActive ? activeOrange : lineMuted,
                          dashed: !(isDone || isNextActive),
                        ),
                      ),
                    )
                  else
                    const SizedBox(height: 8),
                  Container(
                    width: isNextActive ? 24 : 20,
                    height: isNextActive ? 24 : 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDone
                          ? ShodashaTheme.success
                          : (isCancelled || isFailed)
                          ? ShodashaTheme.danger
                          : isNextActive
                          ? activeOrange
                          : ShodashaTheme.surfaceOf(context),
                      border: Border.all(
                        color: isDone
                            ? ShodashaTheme.success
                            : (isCancelled || isFailed)
                            ? ShodashaTheme.danger
                            : isNextActive
                            ? Colors.white
                            : ShodashaTheme.mutedOf(context),
                        width: isNextActive ? 3 : 2,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: isDone
                        ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
                        : (isCancelled || isFailed)
                        ? const Icon(Icons.close_rounded, size: 12, color: Colors.white)
                        : isNextActive
                        ? const Icon(Icons.local_shipping_rounded, size: 12, color: Colors.white)
                        : Text(
                            '${stop.seq}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                  ),
                  if (!isLast)
                    Expanded(
                      child: SizedBox(
                        width: 4,
                        child: CustomPaint(
                          painter: _VendorTrackPainter(
                            color: isDone ? ShodashaTheme.success : lineMuted,
                            dashed: !isDone,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: isCancelled
                      ? (ShodashaTheme.isDark(context)
                          ? const Color(0xFF3F1D24)
                          : ShodashaTheme.dangerTint)
                      : ShodashaTheme.surfaceOf(context),
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onTapStop();
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isCancelled
                              ? ShodashaTheme.danger.withValues(alpha: 0.45)
                              : isNextActive
                              ? activeOrange.withValues(alpha: 0.55)
                              : ShodashaTheme.borderOf(context),
                          width: isNextActive ? 1.5 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      timeLabel,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: accent,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      stop.customerName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ShodashaType.bodyBoldOf(context),
                                    ),
                                    Text(
                                      isCancelled
                                          ? 'Order cancelled'
                                          : isFailed
                                          ? 'Delivery failed'
                                          : moneyLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ShodashaType.micro.copyWith(
                                        color: (isCancelled || isFailed)
                                            ? ShodashaTheme.dangerInkOf(context)
                                            : isDone
                                            ? ShodashaTheme.successInkOf(context)
                                            : ShodashaTheme.blueAccentOf(context),
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (onNavigate != null && onWhatsApp == null && stop.address.isNotEmpty)
                                IconButton(
                                  icon: Icon(
                                    Icons.navigation_outlined,
                                    color: ShodashaTheme.blueAccentOf(context),
                                    size: 18,
                                  ),
                                  tooltip: 'Navigate',
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  padding: EdgeInsets.zero,
                                  onPressed: onNavigate,
                                ),
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: isNextActive
                                      ? activeOrange.withValues(alpha: 0.14)
                                      : isDone
                                      ? ShodashaTheme.successTintOf(context)
                                      : ShodashaTheme.surfaceElevatedOf(context),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  isDone
                                      ? Icons.verified_rounded
                                      : isNextActive
                                      ? Icons.storefront_rounded
                                      : Icons.home_rounded,
                                  size: 18,
                                  color: isNextActive
                                      ? activeOrange
                                      : isDone
                                      ? ShodashaTheme.successInkOf(context)
                                      : ShodashaTheme.mutedOf(context),
                                ),
                              ),
                            ],
                          ),
                          if (stop.address.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              stop.address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ShodashaType.microOf(context),
                            ),
                          ],
                          if (onWhatsApp != null) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                TextButton.icon(
                                  onPressed: onWhatsApp,
                                  icon: const Icon(Icons.chat_rounded, size: 16),
                                  label: const Text('Send WhatsApp'),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(44, 38),
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                  ),
                                ),
                                const Spacer(),
                                if (onNavigate != null && stop.address.isNotEmpty)
                                  IconButton(
                                    icon: Icon(
                                      Icons.navigation_outlined,
                                      color: ShodashaTheme.blueAccentOf(context),
                                      size: 20,
                                    ),
                                    tooltip: 'Navigate',
                                    constraints: const BoxConstraints(
                                      minWidth: 44,
                                      minHeight: 44,
                                    ),
                                    onPressed: onNavigate,
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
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

class _VendorTrackPainter extends CustomPainter {
  _VendorTrackPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    if (!dashed) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      return;
    }
    const dash = 5.0;
    const gap = 4.0;
    double y = 2;
    while (y < size.height) {
      final end = (y + dash).clamp(0.0, size.height);
      canvas.drawLine(Offset(x, y), Offset(x, end), paint);
      y += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _VendorTrackPainter old) =>
      old.color != color || old.dashed != dashed;
}

Future<void> showVendorCustomerHistorySheet(
  BuildContext context, {
  required ApiClient api,
  required RouteStop stop,
  required VoidCallback onOpenStopDetail,
  VoidCallback? onPinUpdated,
}) async {
  await showAppSheet<void>(
    context: context,
    builder: (_) => _VendorCustomerHistorySheet(
      api: api,
      stop: stop,
      onOpenStopDetail: onOpenStopDetail,
      onPinUpdated: onPinUpdated,
    ),
  );
}

class _VendorCustomerHistorySheet extends StatefulWidget {
  const _VendorCustomerHistorySheet({
    required this.api,
    required this.stop,
    required this.onOpenStopDetail,
    this.onPinUpdated,
  });

  final ApiClient api;
  final RouteStop stop;
  final VoidCallback onOpenStopDetail;
  final VoidCallback? onPinUpdated;

  @override
  State<_VendorCustomerHistorySheet> createState() =>
      _VendorCustomerHistorySheetState();
}

class _VendorCustomerHistorySheetState
    extends State<_VendorCustomerHistorySheet> {
  bool _loading = true;
  bool _pinBusy = false;
  String? _error;
  Map<String, dynamic>? _data;
  String _vendorName = 'Vendor';
  String _vendorPhone = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final me = await widget.api.me();
      final u = me['user'] is Map ? me['user'] as Map : me;
      _vendorName = (u['name'] ?? 'Vendor').toString();
      _vendorPhone = (u['phone'] ?? '').toString();
    } catch (_) {}
    if (widget.stop.customerId.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'No customer history linked to this stop.';
        });
      }
      return;
    }
    try {
      final res = await widget.api.getCustomerHistory(widget.stop.customerId);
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

  Future<void> _setPinHere() async {
    if (_pinBusy || widget.stop.customerId.isEmpty) return;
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
            'Location permission needed to set pin.',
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
      await widget.api.updateCustomerPin(
        customerId: widget.stop.customerId,
        lat: pos.latitude,
        lng: pos.longitude,
      );
      if (!mounted) return;
      showAppToast(context, 'Customer GPS pin updated', tone: AppToastTone.success);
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
    final orders = (_data?['orders'] as List?) ?? const [];
    final held = (ledger['held'] as num?)?.toInt() ?? widget.stop.jarsHeld ?? 0;
    final dues = (ledger['dues'] as num?)?.toInt() ?? 0;
    final hasPin =
        (cust['lat'] != null && cust['lng'] != null) ||
        (widget.stop.lat != null && widget.stop.lng != null);
    final phone =
        (cust['phone']?.toString() ?? widget.stop.customerPhone).trim();
    final deliveredIst = formatVendorIstTime(widget.stop.syncedAt);

    return AppSheet(
      title: widget.stop.customerName,
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.stop.address.isNotEmpty)
            Text(
              widget.stop.address,
              style: ShodashaType.micro.copyWith(
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _VChip(label: '$held jars held', bg: ShodashaTheme.blueTintOf(context), fg: ShodashaTheme.blueAccentOf(context)),
              _VChip(
                label: 'Dues: ${rupees(dues)}',
                bg: dues > 0 ? ShodashaTheme.warningTintOf(context) : ShodashaTheme.successTintOf(context),
                fg: dues > 0 ? ShodashaTheme.warningInkOf(context) : ShodashaTheme.successInkOf(context),
              ),
              _VChip(
                label: hasPin ? 'Exact pin saved' : 'Pin missing',
                bg: hasPin ? ShodashaTheme.successTintOf(context) : ShodashaTheme.warningTintOf(context),
                fg: hasPin ? ShodashaTheme.successInkOf(context) : ShodashaTheme.warningInkOf(context),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton(
                label: 'Open Stop Details',
                kind: AppButtonKind.primary,
                expand: false,
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenStopDetail();
                },
              ),
              if (phone.isNotEmpty && widget.stop.isDone)
                AppButton(
                  label: 'WhatsApp Receipt',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.chat_rounded,
                  onPressed: () => unawaited(
                    launchVendorDeliveryWhatsApp(
                      context,
                      customerName: widget.stop.customerName,
                      customerPhone: phone,
                      fullsDelivered: widget.stop.fullsExpected,
                      emptiesReturned: widget.stop.emptiesExpected,
                      cashCollectedPaise: widget.stop.cashCollectedPaise,
                      senderName: widget.stop.riderName.isNotEmpty
                          ? widget.stop.riderName
                          : _vendorName,
                      senderPhone: _vendorPhone,
                      senderRoleLabel:
                          widget.stop.riderName.isNotEmpty ? 'Rider / Vendor' : 'Vendor',
                      deliveredTimeLabel: deliveredIst,
                    ),
                  ),
                ),
              if (!hasPin && widget.stop.customerId.isNotEmpty)
                AppButton(
                  label: _pinBusy ? 'Pinning…' : 'Set GPS pin',
                  kind: AppButtonKind.secondary,
                  expand: false,
                  icon: Icons.add_location_alt_outlined,
                  onPressed: _pinBusy ? null : _setPinHere,
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Order History', style: ShodashaType.bodyBoldOf(context)),
          const SizedBox(height: 8),
          if (_loading)
            const ShimmerSkeleton(height: 64)
          else if (_error != null)
            Text(_error!, style: TextStyle(color: ShodashaTheme.mutedOf(context)))
          else if (orders.isEmpty)
            Text('No past orders yet.', style: TextStyle(color: ShodashaTheme.mutedOf(context)))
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
                  final delivTime = formatVendorIstTime(o['delivered_at']?.toString());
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
                                  fontFeatures: const [FontFeature.tabularFigures()],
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
                          rupees(total),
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

class _VChip extends StatelessWidget {
  const _VChip({required this.label, required this.bg, required this.fg});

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
