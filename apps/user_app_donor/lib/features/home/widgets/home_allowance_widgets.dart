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
          child: AnimatedContainer(
            duration: duration,
            curve: curve,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: _pressed
                    ? const [Color(0xFF0369A1), Color(0xFF075985)]
                    : const [Color(0xFF0EA5E9), Color(0xFF0284C7)],
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: ShodashaTheme.blue.withValues(
                    alpha: _pressed ? 0.16 : 0.28,
                  ),
                  blurRadius: _pressed ? 8 : 16,
                  offset: Offset(0, _pressed ? 2 : 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.calendar_month_rounded,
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
                    child: const Icon(
                      Icons.arrow_forward_rounded,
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

    final accent = ShodashaTheme.blueAccentOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceElevatedOf(context).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: atLimit
              ? warningInk.withValues(alpha: 0.45)
              : ShodashaTheme.borderOf(context),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                atLimit
                    ? Icons.info_outline_rounded
                    : Icons.water_drop_outlined,
                size: 16,
                color: atLimit ? warningInk : accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  atLimit
                      ? "Today's $limit-jar limit reached"
                      : "Today's jar allowance: $used of $limit used",
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              if (pendingReq != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.blueTintOf(context),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Pending vendor',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                )
              else if (atLimit || remaining <= 2)
                TextButton(
                  onPressed: onRequestExtra,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Request extra',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent,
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
              backgroundColor: ShodashaTheme.skeletonOf(context),
              valueColor: AlwaysStoppedAnimation<Color>(
                atLimit ? warningInk : accent,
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Extra jar request sent to your vendor')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message.isNotEmpty
            ? e.message
            : 'Could not send extra jar request';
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
    final bottom = math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.viewInsetsOf(context).bottom,
    );
    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottom),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Daily jar limit reached',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'You have reached your $limit-jar limit for today. Ask your vendor to approve extra jars, or contact them directly.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: ShodashaTheme.mutedOf(context),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    'Extra jars needed',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    tooltip: 'Decrease extra jars',
                    onPressed: _qty > 1 ? () => setState(() => _qty--) : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  AnimatedSwitcher(
                    duration: Duration(
                      milliseconds: MediaQuery.disableAnimationsOf(context)
                          ? 0
                          : 140,
                    ),
                    switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.15),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: Text(
                      '$_qty',
                      key: ValueKey(_qty),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    tooltip: 'Increase extra jars',
                    onPressed: _qty < 20 ? () => setState(() => _qty++) : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Note for vendor (optional)',
                  hintText: 'e.g. Guests at home today',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(
                    color: ShodashaTheme.dangerInkOf(context),
                    fontSize: 12.5,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop(false);
                        widget.onContactVendor();
                      },
                      icon: const Icon(Icons.call_outlined, size: 18),
                      label: const Text('Call vendor'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _sending ? null : _submit,
                      child: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Send request'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
