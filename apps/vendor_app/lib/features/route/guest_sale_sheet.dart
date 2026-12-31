import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import '../../shared/ui/labeled_jar_stepper.dart';

/// Relocated from Daily Jar Sheet: lets vendors record walk-in guest or extra
/// jar counter sales directly from Today's Route without a separate sheet page.
Future<bool?> showGuestSaleSheet(
  BuildContext context, {
  required ApiClient api,
}) {
  return showAppSheet<bool>(
    context: context,
    builder: (_) => _GuestSaleSheet(api: api),
  );
}

class _GuestSaleSheet extends StatefulWidget {
  const _GuestSaleSheet({required this.api});

  final ApiClient api;

  @override
  State<_GuestSaleSheet> createState() => _GuestSaleSheetState();
}

class _GuestSaleSheetState extends State<_GuestSaleSheet> {
  final _labelCtrl = TextEditingController();
  final _rateCtrl = TextEditingController(text: '30');
  var _saleKind = 'guest_order';
  var _qty = 1;
  var _empties = 0;
  var _pmode = 'cash';
  var _busy = false;
  var _saved = false;
  String? _err;
  final String _idemKey = const Uuid().v4();

  @override
  void dispose() {
    _labelCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _saved) return;
    final r = int.tryParse(_rateCtrl.text.trim());
    if (r == null || r < 20 || r > 100) {
      setState(() => _err = 'Rate must be ₹20–₹100');
      return;
    }
    final lbl = _labelCtrl.text.trim();
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await widget.api.commitDailySheet(
        guestEntries: [
          {
            'sale_kind': _saleKind,
            'customer_label': lbl.isEmpty ? 'Walk-in guest' : lbl,
            'sku': 'container_20l',
            'qty': _qty,
            'empties_returned': _empties,
            'unit_paise': r * 100,
            'payment_mode': _pmode,
            'note': '',
            'idempotency_key': _idemKey,
          },
        ],
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _err = friendlyErrorText(e, fallback: 'Could not save guest sale');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _err = 'Could not save guest sale';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final unitRs = int.tryParse(_rateCtrl.text.trim()) ?? 30;
    final totalRs = _qty * unitRs;
    return PopScope(
      canPop: !_busy && !_saved,
      child: AppSheet(
      title: 'Add guest or extra sale',
      onClose: (_busy || _saved) ? null : () => Navigator.of(context).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'guest_order', label: Text('Guest order')),
              ButtonSegment(value: 'extra_order', label: Text('Extra order')),
            ],
            selected: {_saleKind},
            onSelectionChanged: (v) => setState(() => _saleKind = v.first),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _labelCtrl,
            decoration: const InputDecoration(
              labelText: 'Guest / Shop name or note',
              hintText: 'Walk-in counter, Event tent, etc.',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: LabeledJarStepper(
                  label: '20L Jars',
                  value: _qty,
                  minValue: 1,
                  onDec: () => setState(() => _qty--),
                  onInc: () => setState(() => _qty++),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _rateCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() => _err = null),
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Rate (₹)',
                    prefixText: '₹ ',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          LabeledJarStepper(
            label: 'Empties returned',
            value: _empties,
            onDec: () => setState(() => _empties--),
            onInc: () => setState(() => _empties++),
          ),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'cash', label: Text('Cash')),
              ButtonSegment(value: 'upi', label: Text('UPI')),
            ],
            selected: {_pmode},
            onSelectionChanged: (v) => setState(() {
              _pmode = v.first;
              _err = null;
            }),
          ),
          if (_err != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _err!,
              style: TextStyle(
                color: ShodashaTheme.dangerInkOf(context),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Save sale · ₹$totalRs',
            kind: AppButtonKind.money,
            busy: _busy,
            success: _saved,
            busyLabel: 'Saving…',
            successLabel: 'Sale saved',
            onPressed: (_busy || _saved) ? null : _submit,
          ),
        ],
      ),
      ),
    );
  }
}
