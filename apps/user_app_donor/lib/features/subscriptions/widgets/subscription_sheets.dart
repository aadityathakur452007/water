part of '../subscription_screen.dart';

class _PauseSheet extends StatefulWidget {
  const _PauseSheet();

  @override
  State<_PauseSheet> createState() => _PauseSheetState();
}

class _PauseSheetState extends State<_PauseSheet> {
  String _scenario = '1_day';
  late DateTime _from;
  late DateTime _to;
  String? _error;

  @override
  void initState() {
    super.initState();
    _applyScenario('1_day');
  }

  void _applyScenario(String scenario) {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    setState(() {
      _scenario = scenario;
      _error = null;
      switch (scenario) {
        case '1_day':
          _from = tomorrow;
          _to = tomorrow;
          break;
        case '2_days':
          _from = tomorrow;
          _to = tomorrow.add(const Duration(days: 1));
          break;
        case '1_week':
          _from = tomorrow;
          _to = tomorrow.add(const Duration(days: 6));
          break;
        case 'indefinite':
          _from = tomorrow;
          _to = tomorrow.add(const Duration(days: 365));
          break;
        case 'custom':
          _from = tomorrow;
          _to = tomorrow.add(const Duration(days: 7));
          break;
      }
    });
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final initial = isFrom ? _from : _to;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = picked;
      } else {
        _to = picked;
      }
      _scenario = 'custom';
      _error = null;
    });
  }

  void _confirm() {
    if (_to.compareTo(_from) < 0) {
      setState(() => _error = subStrings['errRange']);
      return;
    }
    Navigator.of(
      context,
    ).pop('${ApiClient.dateOnly(_from)}|${ApiClient.dateOnly(_to)}');
  }

  Widget _scenarioChips() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final s in const [
        ('1_day', '1 Day'),
        ('2_days', '2 Days'),
        ('1_week', '1 Week'),
        ('indefinite', 'Until I Resume'),
        ('custom', 'Custom Dates'),
      ])
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _applyScenario(s.$1),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: ShodashaTheme.minTarget,
            ),
            child: _scenario == s.$1
                ? DewBeadSurface(
                    tone: AppGlassTone.blue,
                    borderRadius: BorderRadius.circular(12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    shadowEnabled: false,
                    child: Text(
                      s.$2,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  )
                : InkSurface(
                    borderRadius: BorderRadius.circular(12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Text(
                      s.$2,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
          ),
        ),
    ],
  );

  Widget _scenarioSummary() {
    String text;
    if (_scenario == '1_day') {
      text = 'Deliveries will pause for tomorrow only and resume automatically the next day.';
    } else if (_scenario == '2_days') {
      text = 'Deliveries will pause for the next 2 days.';
    } else if (_scenario == '1_week') {
      text = 'Deliveries will pause for 7 days (1 week).';
    } else if (_scenario == 'indefinite') {
      text = 'Deliveries will pause starting tomorrow until you choose to resume. You can restart anytime with 1 tap.';
    } else {
      text = 'Pause from ${_from.day}/${_from.month} to ${_to.day}/${_to.month}.';
    }
    return InkSurface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: ShodashaTheme.ink,
          height: 1.35,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: subStrings['pauseTitle']!,
    onClose: () => Navigator.of(context).pop(),
    footer: AppButton(
      label: subStrings['pauseConfirm']!,
      kind: AppButtonKind.primary,
      onPressed: _confirm,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          subStrings['pauseBody']!,
          style: const TextStyle(
            fontSize: 13,
            height: 1.35,
            color: ShodashaTheme.muted,
          ),
        ),
        const SizedBox(height: 16),
        _scenarioChips(),
        const SizedBox(height: 12),
        _scenarioSummary(),
        AppReveal(
          visible: _scenario == 'custom',
          child: Column(
            children: [
              const SizedBox(height: 12),
              _dateRow(
                label: subStrings['fromDate']!,
                date: _from,
                onTap: () => _pickDate(isFrom: true),
              ),
              const SizedBox(height: 8),
              _dateRow(
                label: subStrings['toDate']!,
                date: _to,
                onTap: () => _pickDate(isFrom: false),
              ),
            ],
          ),
        ),
        AppReveal(
          visible: _error != null,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error ?? '',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.danger,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _dateRow({
    required String label,
    required DateTime date,
    required VoidCallback onTap,
  }) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.ink,
          ),
        ),
      ),
      OutlinedButton(onPressed: onTap, child: Text(ApiClient.dateOnly(date))),
    ],
  );
}

/// Cancellation reason; the server computes any final settlement.
class _CancelSheet extends StatefulWidget {
  const _CancelSheet();

  @override
  State<_CancelSheet> createState() => _CancelSheetState();
}

class _CancelSheetState extends State<_CancelSheet> {
  String _reason = "I don't need jars anymore";
  final GlobalKey _reasonKey = GlobalKey();

  void _confirm() {
    Navigator.of(context).pop({'reason': _reason});
  }

  static const List<String> _reasons = [
    "I don't need jars anymore",
    'Moving to another city or area',
    "Delivery time doesn't suit me",
    'Quality or service issue',
    'Something else',
  ];

  @override
  Widget build(BuildContext context) => AppSheet(
    title: subStrings['cancelTitle']!,
    onClose: () => Navigator.of(context).pop(),
    footer: AppButton(
      label: subStrings['cancelConfirm']!,
      kind: AppButtonKind.danger,
      onPressed: _confirm,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkSurface(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppIcon(
                AppIcons.closeCircle,
                color: InkHues.red,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subStrings['cancelBody']!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: ShodashaTheme.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          subStrings['cancelReason']!,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.ink,
          ),
        ),
        const SizedBox(height: 6),
        Builder(
          builder: (btnCtx) => InkSurface(
            key: _reasonKey,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final picked = await showInkPopover<String>(
                  context: btnCtx,
                  anchorKey: _reasonKey,
                  width: 280,
                  options: [
                    for (final reason in _reasons)
                      InkMenuOption(
                        value: reason,
                        label: reason,
                        icon: reason == _reason
                            ? AppIcons.checkCircle
                            : AppIcons.help,
                        iconColor: reason == _reason
                            ? InkHues.blue
                            : InkHues.amber,
                        selected: reason == _reason,
                      ),
                  ],
                );
                if (picked != null && mounted) {
                  setState(() => _reason = picked);
                }
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _reason,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ),
                      const AppIcon(
                        AppIcons.chevronDown,
                        size: 18,
                        color: ShodashaTheme.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Prepaid top-up: shows the real UPI link and polls the plan until the
/// webhook flips `billing_status` to active. Closing early never claims
/// success — the plan card keeps the truthful pending state.
class _TopUpDialog extends StatefulWidget {
  const _TopUpDialog({
    required this.link,
    required this.reference,
    required this.amountPaise,
    required this.launched,
    required this.onCheck,
  });

  final String link;
  final String reference;
  final int? amountPaise;
  final bool launched;
  final Future<bool> Function() onCheck;

  @override
  State<_TopUpDialog> createState() => _TopUpDialogState();
}

class _TopUpDialogState extends State<_TopUpDialog> {
  bool _checking = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _poll();
    });
  }

  Future<void> _poll() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _notice = null;
    });
    for (var i = 0; i < 5; i++) {
      final active = await widget.onCheck();
      if (!mounted) return;
      if (active) {
        Navigator.of(context).pop(true);
        return;
      }
      if (i < 4) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted) return;
      }
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _notice = subStrings['topupStillPending'];
    });
  }

  Future<void> _open() async {
    var ok = false;
    try {
      ok = await launchUrl(
        Uri.parse(widget.link),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _notice = ok ? null : subStrings['topupNoApp'];
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.link));
    if (!mounted) return;
    setState(() => _notice = subStrings['topupCopied']);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    showHandle: false,
    title: _checking
        ? subStrings['topupPendingTitle']!
        : subStrings['topupStarted']!,
    footer: Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        TextButton(
          onPressed: _copy,
          style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
          child: Text(subStrings['topupCopy']!),
        ),
        if (!widget.launched)
          TextButton(
            onPressed: _open,
            style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
            child: Text(subStrings['topupOpen']!),
          ),
        TextButton(
          onPressed: _checking ? null : _poll,
          style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
          child: Text(subStrings['topupCheck']!),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(false),
          style: FilledButton.styleFrom(backgroundColor: ShodashaTheme.blue),
          child: Text(subStrings['topupDone']!),
        ),
      ],
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _checking
              ? subStrings['topupPendingBody']!
              : subStrings['topupBody']!,
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: ShodashaTheme.inkSecondary,
          ),
        ),
        if (widget.amountPaise != null) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Amount', style: TextStyle(fontSize: 13)),
              Text(
                rupeesLabel(widget.amountPaise!),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: ShodashaTheme.ink,
                ),
              ),
            ],
          ),
        ],
        if (_checking) ...[
          const SizedBox(height: 12),
          const Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: ShodashaTheme.blue,
                ),
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Checking for confirmation…',
                  style: TextStyle(fontSize: 12, color: ShodashaTheme.muted),
                ),
              ),
            ],
          ),
        ] else if (_notice != null) ...[
          const SizedBox(height: 10),
          Text(
            _notice!,
            style: const TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.muted,
            ),
          ),
        ],
        if (widget.reference.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '${subStrings['duesPayRef']}: ${widget.reference}',
            style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
          ),
        ],
      ],
    ),
  );
}
