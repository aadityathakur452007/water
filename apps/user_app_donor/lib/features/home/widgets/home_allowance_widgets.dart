part of '../customer_home_screen.dart';

class _SubscriptionCtaButton extends StatefulWidget {
  const _SubscriptionCtaButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_SubscriptionCtaButton> createState() => _SubscriptionCtaButtonState();
}

class _SubscriptionCtaButtonState extends State<_SubscriptionCtaButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: _pressed ? 95 : 220);
    final curve = _pressed ? Curves.easeOut : const Cubic(0.23, 1.0, 0.32, 1.0);

    return Semantics(
      button: true,
      label: 'Set up daily water delivery',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? 0.97 : 1.0,
          duration: duration,
          curve: curve,
          child: DewBeadSurface(
            tone: AppGlassTone.blue,
            borderRadius: BorderRadius.circular(18),
            pressed: _pressed,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const AppIcon(
                    AppIcons.calendar,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Set up daily water delivery',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Auto-delivery every morning · Pause anytime',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFE0F2FE),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSlide(
                  offset: _pressed && !reduceMotion
                      ? const Offset(0.18, 0)
                      : Offset.zero,
                  duration: duration,
                  curve: curve,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const AppIcon(
                      AppIcons.forward,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DailyAllowanceStrip extends StatelessWidget {
  const _DailyAllowanceStrip({
    required this.allowance,
    required this.onRequestExtra,
  });

  final Map<String, dynamic> allowance;
  final VoidCallback onRequestExtra;

  @override
  Widget build(BuildContext context) {
    final used = (allowance['used_today'] as num?)?.toInt() ?? 0;
    final limit = (allowance['daily_limit'] as num?)?.toInt() ?? 10;
    final remaining = (allowance['remaining'] as num?)?.toInt() ?? 0;
    final pendingReq = allowance['pending_request'] as Map<String, dynamic>?;
    final ratio = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 1.0;
    final atLimit = remaining <= 0;

    return InkSurface(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(
                atLimit ? AppIcons.info : AppIcons.droplet,
                size: 16,
                color: atLimit ? InkHues.amber : InkHues.blue,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  atLimit
                      ? "Today's $limit-jar limit reached"
                      : "Today's jar allowance: $used of $limit used",
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              if (pendingReq != null)
                const DewPillBadge(
                  label: 'Pending vendor',
                  tone: AppGlassTone.blue,
                  compact: true,
                )
              else if (atLimit || remaining <= 2)
                TextButton(
                  onPressed: onRequestExtra,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(48, ShodashaTheme.minTarget),
                  ),
                  child: const Text(
                    'Request extra',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 5,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                atLimit ? ShodashaTheme.warning : ShodashaTheme.blue,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtraJarRequestSheet extends StatefulWidget {
  const _ExtraJarRequestSheet({
    required this.api,
    required this.addressId,
    required this.allowance,
    required this.onContactVendor,
  });

  final ApiClient api;
  final String addressId;
  final Map<String, dynamic>? allowance;
  final VoidCallback onContactVendor;

  @override
  State<_ExtraJarRequestSheet> createState() => _ExtraJarRequestSheetState();
}

class _ExtraJarRequestSheetState extends State<_ExtraJarRequestSheet> {
  int _qty = 2;
  final _noteCtrl = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.api.requestExtraJars(
        addressId: widget.addressId,
        requestedQty: _qty,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = friendlyErrorText(
          e,
          fallback: 'Could not send extra jar request',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'Could not send extra jar request';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final limit = (widget.allowance?['daily_limit'] as num?)?.toInt() ?? 10;
    return AppSheet(
      title: 'Daily jar limit reached',
      onClose: _sending ? null : () => Navigator.of(context).pop(false),
      footer: Row(
        children: [
          Expanded(
            child: AppButton(
              label: 'Call vendor',
              kind: AppButtonKind.secondary,
              icon: AppIcons.phone,
              onPressed: _sending
                  ? null
                  : () {
                      Navigator.of(context).pop(false);
                      widget.onContactVendor();
                    },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AppButton(
              label: 'Send request',
              kind: AppButtonKind.primary,
              busy: _sending,
              onPressed: _sending ? null : _submit,
            ),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'You have reached your $limit-jar limit for today. Ask your vendor to approve extra jars, or contact them directly.',
            style: const TextStyle(
              fontSize: 13.5,
              color: ShodashaTheme.muted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Extra jars needed',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              AppStepper(
                value: _qty,
                min: 1,
                max: 20,
                onChanged: _sending
                    ? null
                    : (next) => setState(() => _qty = next),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Note for vendor (optional)',
              hintText: 'e.g. Guests at home today',
            ),
          ),
          AppReveal(
            visible: _error != null,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error ?? '',
                style: const TextStyle(
                  color: ShodashaTheme.danger,
                  fontSize: 12.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
