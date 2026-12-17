// S7 — jar-return sheet: qty + pickup address → POST /v1/returns.
//
// Address selection is injected (nullable) so this feature never imports the
// addresses slice; when the host cannot supply a picker the sheet says so and
// keeps submit disabled instead of asking users to type database ids.

import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import 'returns_controller.dart';

/// One address chosen by the host app (id + human label for the sheet).
@immutable
class ReturnAddress {
  const ReturnAddress({required this.id, required this.label});

  final String id;
  final String label;
}

/// Injected picker. The shell/addresses slice shows its own picker and maps
/// the result; returns stays free of cross-feature imports.
typedef ReturnAddressPicker =
    Future<ReturnAddress?> Function(BuildContext context);

/// Minimal UPI VPA check: `localpart@handle`, no spaces. Tolerant of bank
/// handles (`@okhdfcbank`, `@ybl`) and dots/dashes in the local part.
final RegExp _upiVpa = RegExp(
  r'^[a-zA-Z0-9._-]{2,256}@[a-zA-Z][a-zA-Z0-9.]{1,64}$',
);

/// True when [value] looks like a refundable UPI id (server-side truth).
bool isValidUpi(String value) => _upiVpa.hasMatch(value.trim());

class ReturnSheet extends StatefulWidget {
  const ReturnSheet({
    super.key,
    required this.api,
    this.pickAddress,
    this.heldJars = 10,
    this.requireUpi = false,
    this.onSignIn,
  });

  final ApiClient api;
  final ReturnAddressPicker? pickAddress;

  /// Jars currently held by the customer; the return quantity never exceeds it.
  final int heldJars;
  final bool requireUpi;
  final VoidCallback? onSignIn;

  @override
  State<ReturnSheet> createState() => _ReturnSheetState();
}

class _ReturnSheetState extends State<ReturnSheet> {
  late final ReturnsController _controller = ReturnsController(api: widget.api);
  final TextEditingController _upi = TextEditingController();
  ReturnAddress? _address;
  late int _qty = widget.heldJars > 0 ? 1 : 0;

  int get _maxQty => widget.heldJars.clamp(0, 30);

  bool get _valid =>
      _address != null && _qty >= 1 && _qty <= _maxQty;

  @override
  void dispose() {
    _upi.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickAddress() async {
    final pick = widget.pickAddress;
    if (pick == null) return;
    final picked = await pick(context);
    if (!mounted || picked == null) return;
    setState(() => _address = picked);
  }

  Future<void> _send() async {
    FocusScope.of(context).unfocus();
    await _controller.submit(
      qty: _qty,
      addressId: _address!.id,
      upiId: _upi.text.trim(),
    );
    if (!mounted) return;
    final done = _controller.lastRequest;
    if (done != null) {
      Navigator.of(context).pop(done);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_controller.busy,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => AppSheet(
          showHandle: true,
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppButton(
                label: 'Send request',
                busy: _controller.busy,
                onPressed: (_controller.busy || !_valid) ? null : _send,
              ),
              const SizedBox(height: 6),
              const Text(
                'Deposit is refunded after the jars are collected.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: ShodashaTheme.muted),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Return jars',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
                  AppIconButton(
                    tooltip: 'Close',
                    icon: AppIcons.close,
                    onPressed: _controller.busy
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Text(
                'Pickup + refund in 10 working days.',
                style: TextStyle(fontSize: 13, color: ShodashaTheme.muted),
              ),
              const SizedBox(height: 16),
              const Text(
                'How many jars are you returning?',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  AppStepper(
                    value: _qty,
                    min: _maxQty > 0 ? 1 : 0,
                    max: _maxQty,
                    onChanged: _maxQty > 0 && !_controller.busy
                        ? (next) => setState(() => _qty = next)
                        : null,
                  ),
                  const Spacer(),
                  DewPillBadge(
                    label: '$_maxQty held',
                    tone: AppGlassTone.white,
                    compact: true,
                  ),
                ],
              ),
              if (_maxQty == 0) ...[
                const SizedBox(height: 6),
                const Text(
                  'You have no empty jars to return.',
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.muted,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Pickup address',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: 6),
              _AddressCard(
                address: _address,
                enabled: widget.pickAddress != null && !_controller.busy,
                unavailable: widget.pickAddress == null,
                onTap: _pickAddress,
              ),
              const SizedBox(height: 14),
              const InkSurface(
                padding: EdgeInsets.all(12),
                child: Row(
                  children: [
                    AppIcon(
                      AppIcons.rupee,
                      size: 18,
                      color: InkHues.green,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Your jar deposit is refunded in cash when your rider collects empty jars.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ShodashaTheme.ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              AppReveal(
                visible: _controller.error != null,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      const AppIcon(
                        AppIcons.error,
                        size: 16,
                        color: ShodashaTheme.danger,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _controller.error ?? '',
                          style: const TextStyle(
                            color: ShodashaTheme.danger,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (_controller.isAuthError)
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            widget.onSignIn?.call();
                          },
                          child: const Text('Sign in again'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddressCard extends StatelessWidget {
  const _AddressCard({
    required this.address,
    required this.enabled,
    required this.unavailable,
    required this.onTap,
  });

  final ReturnAddress? address;
  final bool enabled;
  final bool unavailable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final content = InkSurface(
      padding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            const AppIcon(AppIcons.mapPin, color: InkHues.blue, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                unavailable
                    ? 'Address selection is unavailable. Add or select an address from Profile first.'
                    : (address?.label ?? 'Choose pickup address'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: address == null ? FontWeight.w500 : FontWeight.w700,
                  color: unavailable || address == null
                      ? ShodashaTheme.muted
                      : ShodashaTheme.ink,
                ),
              ),
            ),
            if (!unavailable && enabled)
              const AppIcon(AppIcons.chevronRight, color: ShodashaTheme.muted),
          ],
        ),
      ),
    );

    if (unavailable || !enabled) return content;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: content,
    );
  }
}
