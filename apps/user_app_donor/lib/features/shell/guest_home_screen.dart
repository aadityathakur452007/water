// Guest browse home (WS-H3a, REQ-A12): public pincode pricing & login wall.
// Never mounts DonorShell or calls authenticated endpoints while signed out.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../../core/donor_locale.dart';

class GuestHomeScreen extends StatefulWidget {
  const GuestHomeScreen({
    super.key,
    required this.onRequestAuth,
    this.api,
  });

  final ApiClient? api;
  final void Function(String action, {String? pincode}) onRequestAuth;

  @override
  State<GuestHomeScreen> createState() => _GuestHomeScreenState();
}

class _GuestHomeScreenState extends State<GuestHomeScreen> {
  final TextEditingController _pinCtrl = TextEditingController();
  bool _checking = false;
  String? _error;
  bool? _serviceable;
  int? _containerPaise;
  String? _checkedPin;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkPincode() async {
    final pin = _pinCtrl.text.trim();
    if (pin.length != 6 || int.tryParse(pin) == null || pin.startsWith('0')) {
      setState(() {
        _error = 'Enter a valid 6-digit Indian pincode.';
        _serviceable = null;
        _containerPaise = null;
      });
      return;
    }
    final api = widget.api;
    if (api == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final raw = await api.send(
        'GET',
        '/catalog',
        query: {'pincode': pin},
        authed: false,
        notifyUnauthorized: false,
      );
      if (!mounted) return;
      final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final serviceable = map['serviceable'] != false;
      int? price;
      final skus = map['skus'];
      if (skus is List) {
        for (final s in skus) {
          if (s is Map &&
              (s['id'] ?? s['sku'] ?? '').toString() == 'container') {
            price = (s['price_paise'] as num?)?.toInt();
            break;
          }
        }
      }
      price ??= (map['container_paise'] as num?)?.toInt();
      setState(() {
        _checking = false;
        _checkedPin = pin;
        _serviceable = serviceable;
        _containerPaise = price;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = 'Could not check pincode right now. Please retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = _checkedPin ?? (_pinCtrl.text.trim().length == 6 ? _pinCtrl.text.trim() : null);
    return ListenableBuilder(
      listenable: DonorLocaleController.instance,
      builder: (context, _) => _buildBody(context, pin),
    );
  }

  Widget _buildBody(BuildContext context, String? pin) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Shodasha',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
                  AppButton(
                    label: 'Sign in',
                    kind: AppButtonKind.secondary,
                    expand: false,
                    onPressed: () => widget.onRequestAuth('signin', pincode: pin),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                dtr(
                  'शुद्ध 20L पानी,\nआपके दरवाजे पर।',
                  'Pure 20L water,\ndelivered to your doorstep.',
                ),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.6,
                  color: ShodashaTheme.ink,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Morning delivery · 7 AM – 12 PM · ₹0 upfront deposit',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ShodashaTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Check delivery & price in your area',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pinCtrl,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.done,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            maxLength: 6,
                            onSubmitted: (_) => _checkPincode(),
                            decoration: const InputDecoration(
                              hintText: '6-digit pincode',
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        AppButton(
                          label: 'Check',
                          kind: AppButtonKind.primary,
                          expand: false,
                          busy: _checking,
                          busyLabel: '…',
                          onPressed: _checking ? null : _checkPincode,
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.danger,
                        ),
                      ),
                    ] else if (_checking) ...[
                      const SizedBox(height: 12),
                      const ShimmerSkeleton(height: 52, radius: 12),
                    ] else if (_serviceable == false) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Not delivering to $_checkedPin yet. Sign in to save your address for launch.',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ] else if (_serviceable == true && _containerPaise != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ShodashaTheme.emeraldTint,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '20L Water Container',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: ShodashaTheme.ink,
                                ),
                              ),
                            ),
                            Text(
                              '₹${(_containerPaise! / 100).round()} / jar',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: ShodashaTheme.emeraldDark,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              AppGradientButton(
                label: 'Order 20L Water',
                onTap: () => widget.onRequestAuth('order', pincode: pin),
              ),
              const SizedBox(height: 10),
              AppButton(
                label: 'Explore Daily & Alternate plans',
                kind: AppButtonKind.secondary,
                onPressed: () => widget.onRequestAuth('plans', pincode: pin),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ShodashaTheme.border),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Simple, transparent delivery',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      '• Pay cash on delivery or monthly postpaid\n'
                      '• ₹0 upfront deposit (₹650 only on damaged/lost jars)\n'
                      '• Easy pause & resume on monthly plans',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ],
      ),
    );
  }
}
