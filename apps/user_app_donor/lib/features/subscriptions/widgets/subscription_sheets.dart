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
    Navigator.of(context)
        .pop('${ApiClient.dateOnly(_from)}|${ApiClient.dateOnly(_to)}');
  }

  Widget _scenarioChips() {
    final accent = ShodashaTheme.blueAccentOf(context);
    return Wrap(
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
          ChoiceChip(
            label: Text(s.$2),
            selected: _scenario == s.$1,
            selectedColor: ShodashaTheme.softBlueTintOf(context),
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _scenario == s.$1 ? accent : ShodashaTheme.inkOf(context),
            ),
            side: BorderSide(
              color: _scenario == s.$1
                  ? accent
                  : ShodashaTheme.borderOf(context),
            ),
            backgroundColor: ShodashaTheme.surfaceElevatedOf(context),
            onSelected: (_) => _applyScenario(s.$1),
          ),
      ],
    );
  }

  Widget _scenarioSummary() {
    final accent = ShodashaTheme.blueAccentOf(context);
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
      text =
          'Pause from ${_from.day}/${_from.month} to ${_to.day}/${_to.month}.';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ShodashaTheme.softBlueTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: accent,
          height: 1.35,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          subStrings['pauseTitle']!,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subStrings['pauseBody']!,
          style: TextStyle(
            fontSize: 13,
            height: 1.35,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        const SizedBox(height: 16),
        _scenarioChips(),
        const SizedBox(height: 12),
        _scenarioSummary(),
        if (_scenario == 'custom') ...[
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
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.dangerInkOf(context),
              ),
            ),
          ),
        const SizedBox(height: 16),
        AppButton(
          label: subStrings['pauseConfirm']!,
          kind: AppButtonKind.primary,
          onPressed: _confirm,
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
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
      ),
      OutlinedButton(onPressed: onTap, child: Text(ApiClient.dateOnly(date))),
    ],
  );
}

/// Cancellation reason; the server computes any final settlement.
class _CancelSheet extends StatefulWidget {
  const _CancelSheet({this.heldJars = 0});

  final int heldJars;

  @override
  State<_CancelSheet> createState() => _CancelSheetState();
}

class _CancelSheetState extends State<_CancelSheet> {
  String _reason = 'I don\'t need jars anymore';
  bool _settleLostJars = false;

  void _confirm() {
    Navigator.of(context).pop({
      'reason': _reason,
      'settle_lost_jars': _settleLostJars ? 'true' : 'false',
    });
  }

  static const List<String> _reasons = [
    "I don't need jars anymore",
    'Moving to another city or area',
    "Delivery time doesn't suit me",
    'Quality or service issue',
    'Something else',
  ];

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      12,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.cancel_outlined,
                color: ShodashaTheme.dangerInkOf(context),
                size: 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subStrings['cancelTitle']!,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              IconButton(
                tooltip: subStrings['close'],
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(context),
              border: Border.all(color: ShodashaTheme.borderOf(context)),
              borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            ),
            child: Text(
              subStrings['cancelBody']!,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            subStrings['cancelReason']!,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _reason,
            isExpanded: true,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            items: [
              for (final reason in _reasons)
                DropdownMenuItem(
                  value: reason,
                  child: Text(
                    reason,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _reason = value);
            },
          ),
          if (widget.heldJars > 0) ...[
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _settleLostJars,
              onChanged: (v) => setState(() => _settleLostJars = v),
              title: Text(
                'Cannot return ${widget.heldJars} held ${widget.heldJars == 1 ? 'jar' : 'jars'}',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              subtitle: Text(
                'Settle unreturned jar charge on bill & clear jar hold',
                style: TextStyle(
                  fontSize: 12,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          AppButton(
            label: subStrings['cancelConfirm']!,
            kind: AppButtonKind.danger,
            onPressed: _confirm,
          ),
        ],
      ),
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
          style: TextButton.styleFrom(
            foregroundColor: ShodashaTheme.blueAccentOf(context),
          ),
          child: Text(subStrings['topupCopy']!),
        ),
        if (!widget.launched)
          TextButton(
            onPressed: _open,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.blueAccentOf(context),
            ),
            child: Text(subStrings['topupOpen']!),
          ),
        TextButton(
          onPressed: _checking ? null : _poll,
          style: TextButton.styleFrom(
            foregroundColor: ShodashaTheme.blueAccentOf(context),
          ),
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
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: ShodashaTheme.inkSecondaryOf(context),
          ),
        ),
        if (widget.amountPaise != null) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Amount',
                style: TextStyle(
                  fontSize: 13,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
              Text(
                rupeesLabel(widget.amountPaise!),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
            ],
          ),
        ],
        if (_checking) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: ShodashaTheme.blueAccentOf(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Checking for confirmation…',
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ),
            ],
          ),
        ] else if (_notice != null) ...[
          const SizedBox(height: 10),
          Text(
            _notice!,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
        ],
        if (widget.reference.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '${subStrings['duesPayRef']}: ${widget.reference}',
            style: TextStyle(
              fontSize: 12,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
        ],
      ],
    ),
  );
}
