// Support screen: verify a dispute/quality task by id (from push/admin).
// Explicit _SupportMode enum, emerald glass header, shimmer skeleton, and AppToast.

import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import '../../core/cascade.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show DraftDebouncer, FormDraftStore;
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import 'support_controller.dart';

enum _SupportMode { dispute, quality }

class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key, required this.controller});

  final SupportController controller;

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  final _id = TextEditingController();
  final _note = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _draft = DraftDebouncer();
  static const _draftId = 'vendor.support';
  String _check = 'seal';
  _SupportMode _mode = _SupportMode.dispute;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    _id.addListener(_saveDraftSoon);
    _note.addListener(_saveDraftSoon);
    _restoreDraft();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.loadQueue();
    });
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    if (_id.text.isEmpty && saved['id'] is String) {
      _id.text = saved['id'] as String;
    }
    if (_note.text.isEmpty && saved['note'] is String) {
      _note.text = saved['note'] as String;
    }
    if (saved['check'] is String) {
      setState(() => _check = saved['check'] as String);
    }
  }

  void _saveDraftSoon() {
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'id': _id.text,
          'note': _note.text,
          'check': _check,
        }),
      );
    });
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _draft.dispose();
    _id.removeListener(_saveDraftSoon);
    _note.removeListener(_saveDraftSoon);
    widget.controller.removeListener(_onChange);
    _id.dispose();
    _note.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit(bool agree) async {
    final id = _id.text.trim();
    if (id.isEmpty) return;
    final confirmed = await showConfirmSheet(
      context: context,
      title: agree
          ? (_mode == _SupportMode.quality
              ? 'Confirm quality check?'
              : 'Agree with complaint?')
          : (_mode == _SupportMode.quality
              ? 'Reject quality check?'
              : 'Disagree with complaint?'),
      message: agree
          ? 'Record verification as agreed for $id.'
          : 'Record verification as disagreed for $id.',
      confirmLabel: agree ? 'Confirm agree' : 'Confirm disagree',
      destructive: agree,
    );
    if (confirmed != true || !mounted) return;
    final ok = _mode == _SupportMode.quality
        ? await widget.controller.checkQuality(
            incidentId: id,
            agree: agree,
            check: _check,
            note: _note.text.trim(),
          )
        : await widget.controller.verifyComplaint(
            complaintId: id,
            agree: agree,
            note: _note.text.trim(),
          );
    if (mounted && widget.controller.notice != null) {
      showAppToast(
        context,
        widget.controller.notice!,
        tone: ok ? AppToastTone.success : AppToastTone.error,
      );
      widget.controller.clearNotice();
      if (ok) {
        unawaited(FormDraftStore.clear(_draftId));
        _id.clear();
        _note.clear();
      }
    }
  }

  Widget _queueTile(Map<String, Object?> q) {
    return Material(
      color: ShodashaTheme.surfaceOf(context),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        title: Text(
          '${q['reason_code'] ?? 'other'} · ${q['order_id'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
        ),
        subtitle: Text(
          (q['text'] ?? '').toString().isEmpty
              ? (q['status'] ?? 'open').toString()
              : (q['text'] ?? '').toString(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: ShodashaTheme.mutedOf(context), fontSize: 13),
        ),
        trailing: Text(
          (q['status'] ?? '').toString(),
          style: TextStyle(
            color: ShodashaTheme.successInkOf(context),
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
        onTap: () => setState(() {
          _mode = _SupportMode.dispute;
          _id.text = (q['id'] ?? '').toString();
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isQuality = _mode == _SupportMode.quality;
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: vtr('सहायता', 'Support'),
                  showBack: true,
                  trailing: EmeraldBubbleIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: 'Refresh',
                    onPressed: c.loadQueue,
                  ),
                ),
                Expanded(
                  child: PrimaryScrollController(
                    controller: _scrollCtrl,
                    child: Scrollbar(
                      controller: _scrollCtrl,
                      child: ListView(
                        controller: _scrollCtrl,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.fromLTRB(
                          24,
                          4,
                          24,
                          BottomPadding.of(context, minimum: 116),
                        ),
                        children: [
                          SectionHeader(
                            topPadding: 4,
                            title: 'Dispute queue',
                            trailing: !c.queueLoading
                                ? Text(
                                    '${c.queue.length}',
                                    style: TextStyle(
                                      color: ShodashaTheme.mutedOf(context),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  )
                                : null,
                          ),
                          if (c.queueLoading)
                            const Padding(
                              padding: EdgeInsets.only(bottom: AppSpacing.md),
                              child: ShimmerSkeleton(height: 76),
                            )
                          else if (c.queueError != null)
                            LiquidGlassCard(
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.cloud_off_rounded,
                                    color: ShodashaTheme.mutedOf(context),
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Expanded(child: Text(c.queueError!)),
                                  AppButton(
                                    label: 'Retry',
                                    kind: AppButtonKind.secondary,
                                    expand: false,
                                    height: 44,
                                    onPressed: c.loadQueue,
                                  ),
                                ],
                              ),
                            )
                          else if (c.queue.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              decoration: BoxDecoration(
                                color: ShodashaTheme.surfaceOf(context),
                                borderRadius: BorderRadius.circular(
                                  ShodashaTheme.radius,
                                ),
                                border: Border.all(
                                  color: ShodashaTheme.borderOf(context),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_outline_rounded,
                                    color: ShodashaTheme.successInkOf(context),
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Expanded(
                                    child: Text(
                                      'No open disputes — you can still verify by ID below.',
                                      style: TextStyle(
                                        color: ShodashaTheme.inkSecondaryOf(
                                          context,
                                        ),
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            CascadeScope(
                              itemCount: c.queue.length,
                              child: Column(
                                children: [
                                  for (var qi = 0; qi < c.queue.length; qi++)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        bottom: qi < c.queue.length - 1
                                            ? AppSpacing.sm
                                            : 0,
                                      ),
                                      child: CascadeItem(
                                        index: qi,
                                        child: _queueTile(c.queue[qi]),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          const SectionHeader(title: 'Verify by ID'),
                          LiquidGlassCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SegmentedButton<_SupportMode>(
                                  segments: const [
                                    ButtonSegment(
                                      value: _SupportMode.dispute,
                                      label: Text('Dispute'),
                                    ),
                                    ButtonSegment(
                                      value: _SupportMode.quality,
                                      label: Text('Quality'),
                                    ),
                                  ],
                                  selected: {_mode},
                                  onSelectionChanged: (s) =>
                                      setState(() => _mode = s.first),
                                ),
                                const SizedBox(height: AppSpacing.md),
                                TextField(
                                  controller: _id,
                                  autocorrect: false,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    labelText: isQuality
                                        ? 'Incident ID'
                                        : 'Complaint ID',
                                  ),
                                ),
                                if (isQuality) ...[
                                  const SizedBox(height: AppSpacing.md),
                                  DropdownButtonFormField<String>(
                                    initialValue: _check,
                                    decoration: const InputDecoration(
                                      labelText: 'Check',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'seal',
                                        child: Text('Seal'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'smell',
                                        child: Text('Smell'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'visual',
                                        child: Text('Visual'),
                                      ),
                                    ],
                                    onChanged: (v) =>
                                        setState(() => _check = v ?? 'seal'),
                                  ),
                                ],
                                const SizedBox(height: AppSpacing.md),
                                TextField(
                                  controller: _note,
                                  maxLength: 500,
                                  maxLines: 2,
                                  decoration: const InputDecoration(
                                    labelText: 'Note (up to 500 chars)',
                                    counterText: '',
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.md),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppButton(
                                        label: vtr('सहमत हैं', 'Agree'),
                                        kind: AppButtonKind.primary,
                                        busy: c.submitting,
                                        busyLabel: 'Submitting…',
                                        onPressed: c.submitting ||
                                                _id.text.trim().isEmpty
                                            ? null
                                            : () => _submit(true),
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.md),
                                    Expanded(
                                      child: AppButton(
                                        label: vtr('असहमत', 'Disagree'),
                                        kind: AppButtonKind.secondary,
                                        busy: c.submitting,
                                        busyLabel: 'Submitting…',
                                        onPressed: c.submitting ||
                                                _id.text.trim().isEmpty
                                            ? null
                                            : () => _submit(false),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'Quantity, deposit, and cap disputes resolve from system records. Quality checks require door verification (3-day window; water quality 24h).',
                            style: TextStyle(
                              color: ShodashaTheme.mutedOf(context),
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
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
