// Duty screen: emerald glass on/off switch, capacity meters, and rarely-used Stockout SOS.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import 'duty_controller.dart';

class DutyScreen extends StatefulWidget {
  const DutyScreen({super.key, required this.controller, this.api});

  final DutyController controller;
  final ApiClient? api;

  @override
  State<DutyScreen> createState() => _DutyScreenState();
}

class _DutyScreenState extends State<DutyScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  Future<(int, String)?> _promptDayClose(
    BuildContext context, {
    required int inHandPaise,
  }) {
    return showAppSheet<(int, String)?>(
      context: context,
      builder: (_) => _DutyOffCloseSheet(inHandPaise: inHandPaise),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _stockoutPrompt() async {
    final api = widget.api;
    if (api == null) return;
    final reasonCtrl = TextEditingController();
    final ok = await showAppSheet<bool>(
      context: context,
      builder: (ctx) => AppSheet(
        title: 'Report Stockout (SOS)',
        onClose: () => Navigator.of(ctx).pop(false),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'If your vehicle has run out of water stock, remaining pending stops will be repooled so another partner can deliver them.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: ShodashaTheme.inkSecondaryOf(ctx),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(
                labelText: 'Reason',
                hintText: 'e.g. Stock finished, vehicle breakdown',
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            AppButton(
              label: 'Report Stockout',
              kind: AppButtonKind.danger,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: AppSpacing.xs),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      try {
        final res = await api.reportStockout(reason: reasonCtrl.text.trim());
        final repooled = res['repooled_stops'] ?? 0;
        if (mounted) {
          showAppToast(
            context,
            'Stockout reported. $repooled stops repooled.',
            tone: AppToastTone.info,
          );
          widget.controller.load();
        }
      } catch (e) {
        if (mounted) {
          showAppToast(context, 'Report failed: $e', tone: AppToastTone.error);
        }
      }
    }
    reasonCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 220),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(title: vtr('ड्यूटी', 'Duty'), showBack: true),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(DutyController c) {
    if (c.state == DutyState.loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
        children: const [ShimmerSkeleton(height: 170, radius: 22)],
      );
    }
    if (c.state == DutyState.error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LiquidGlassIcon(
                icon: Icons.error_outline_rounded,
                size: 60,
                iconSize: 28,
                color: ShodashaTheme.dangerInkOf(context),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                c.error ?? 'Could not load duty status',
                textAlign: TextAlign.center,
                style: TextStyle(color: ShodashaTheme.inkSecondaryOf(context)),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Try again',
                kind: AppButtonKind.primary,
                expand: false,
                onPressed: () => c.load(),
              ),
            ],
          ),
        ),
      );
    }

    return PrimaryScrollController(
      controller: _scrollCtrl,
      child: Scrollbar(
        controller: _scrollCtrl,
        child: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            24,
            4,
            24,
            BottomPadding.of(context, minimum: 28),
          ),
          children: [
            LiquidGlassCard(
              tinted: c.onDuty,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.onDuty
                              ? vtr('ड्यूटी पर', 'On Duty')
                              : vtr('छुट्टी', 'Off Duty'),
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: ShodashaTheme.inkOf(context),
                          ),
                        ),
                      ),
                      if (c.updating) ...[
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ShodashaTheme.blueAccentOf(context),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      AppSwitch(
                        value: c.onDuty,
                        activeColor: ShodashaTheme.blueAccentOf(context),
                        semanticLabel: c.onDuty
                            ? vtr('ड्यूटी पर', 'On Duty')
                            : vtr('छुट्टी', 'Off Duty'),
                        onChanged: c.updating
                            ? (_) {}
                            : (v) async {
                                int? declaredPaise;
                                String closeNote = '';
                                if (!v && c.onDuty) {
                                  final decl = await _promptDayClose(
                                    context,
                                    inHandPaise: c.cashInHand,
                                  );
                                  if (decl == null || !mounted) return;
                                  declaredPaise = decl.$1;
                                  closeNote = decl.$2;
                                }
                                final changed = await c.setDuty(
                                  v,
                                  declaredPaise: declaredPaise,
                                  note: closeNote,
                                );
                                if (!changed && mounted && c.error != null) {
                                  showAppToast(
                                    context,
                                    c.error!,
                                    tone: AppToastTone.error,
                                  );
                                }
                              },
                      ),
                    ],
                  ),
                  if (c.since != null)
                    Text(
                      'Since: ${c.since}',
                      style: TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  if (!c.onDuty && c.lastRepooled > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        '${c.lastRepooled} stops returned to pool for dispatch',
                        style: TextStyle(
                          color: ShodashaTheme.warningInkOf(context),
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Stops: ${c.stopsToday}/${c.maxStops} · Jars: ${c.jarsAllocated}/${c.maxJars}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      minHeight: 7,
                      value: c.maxStops == 0
                          ? 0
                          : (c.stopsToday / c.maxStops).clamp(0.0, 1.0),
                      backgroundColor: ShodashaTheme.borderOf(context),
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    vtr(
                      'हाथ में: ${rupees(c.cashInHand)}',
                      'Cash in hand: ${rupees(c.cashInHand)}',
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: ShodashaTheme.successInkOf(context),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.api != null) ...[
              const SectionHeader(title: 'Emergency'),
              AppButton(
                label: 'Report Stockout (SOS)',
                kind: AppButtonKind.danger,
                icon: Icons.warning_amber_rounded,
                onPressed: _stockoutPrompt,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DutyOffCloseSheet extends StatefulWidget {
  const _DutyOffCloseSheet({required this.inHandPaise});

  final int inHandPaise;

  @override
  State<_DutyOffCloseSheet> createState() => _DutyOffCloseSheetState();
}

class _DutyOffCloseSheetState extends State<_DutyOffCloseSheet> {
  late final TextEditingController _cashCtrl;
  final _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cashCtrl = TextEditingController(text: '${widget.inHandPaise ~/ 100}');
  }

  @override
  void dispose() {
    _cashCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final countedRs = int.tryParse(_cashCtrl.text.trim()) ?? 0;
    final sysRs = widget.inHandPaise ~/ 100;
    final diffRs = countedRs - sysRs;
    final diffLabel = diffRs == 0
        ? 'Exact match'
        : diffRs < 0
        ? 'Short ₹${diffRs.abs()}'
        : 'Excess ₹$diffRs';

    return AppSheet(
      title: 'Turn off duty?',
      onClose: () => Navigator.of(context).pop(null),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Remaining pending stops for today will be paused and repooled. Declare your physical cash count against agency cash in hand.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'System cash in hand: ${rupees(widget.inHandPaise)} · $diffLabel',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _cashCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Day-close cash counted (₹)',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Yes, turn off',
            kind: AppButtonKind.danger,
            onPressed: () {
              final rs = int.tryParse(_cashCtrl.text.trim()) ?? 0;
              Navigator.of(context).pop((rs * 100, _noteCtrl.text.trim()));
            },
          ),
          const SizedBox(height: AppSpacing.xs),
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Keep on duty'),
          ),
        ],
      ),
    );
  }
}
