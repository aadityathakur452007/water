// Duty screen: emerald glass on/off switch, capacity meters, and rarely-used Stockout SOS.

import 'package:material_ui/material_ui.dart';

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
      builder: (ctx) => AppSheetDisposeScope(
        onDispose: reasonCtrl.dispose,
        child: AppSheet(
          title: 'Report Stockout (SOS)',
          onClose: () => Navigator.of(ctx).pop(false),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'If your vehicle has run out of water stock, remaining pending stops will be repooled so another partner can deliver them.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: ShodashaTheme.inkSecondary,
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
      ),
    );

    if (ok == true && mounted) {
      try {
        final reason = reasonCtrl.text.trim();
        final res = await api.reportStockout(reason: reason);
        final repooled = res['repooled_stops'] ?? 0;
        if (mounted) {
          showAppToast(
            context,
            'Stockout reported · $repooled stops repooled',
            tone: AppToastTone.info,
          );
          widget.controller.load();
        }
      } catch (e) {
        if (mounted) {
          showAppToast(
            context,
            friendlyErrorText(
              e,
              fallback: 'Could not report stockout. Try again.',
            ),
            tone: AppToastTone.error,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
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
              const LiquidGlassIcon(
                icon: Icons.error_outline_rounded,
                size: 60,
                iconSize: 28,
                color: ShodashaTheme.danger,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                c.error ?? 'Could not load duty status',
                textAlign: TextAlign.center,
                style: const TextStyle(color: ShodashaTheme.inkSecondary),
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
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ),
                      if (c.updating) ...[
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ShodashaTheme.blue,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      AppSwitch(
                        value: c.onDuty,
                        activeColor: ShodashaTheme.blue,
                        semanticLabel: c.onDuty
                            ? vtr('ड्यूटी पर', 'On Duty')
                            : vtr('छुट्टी', 'Off Duty'),
                        onChanged: c.updating
                            ? (_) {}
                            : (v) async {
                                if (!v && c.onDuty) {
                                  final ok = await showConfirmSheet(
                                    context: context,
                                    title: 'Turn off duty?',
                                    message: 'Remaining pending stops for today will be paused and repooled. Are you sure?',
                                    confirmLabel: 'Yes, turn off',
                                    cancelLabel: 'Keep on duty',
                                    destructive: true,
                                  );
                                  if (ok != true || !mounted) return;
                                }
                                final changed = await c.setDuty(v);
                                if (!changed && mounted && c.error != null) {
                                  showAppToast(
                                    context,
                                    c.error!,
                                    tone: AppToastTone.error,
                                  );
                                } else if (changed && v && mounted) {
                                  showAppToast(
                                    context,
                                    'On duty',
                                    tone: AppToastTone.success,
                                  );
                                }
                              },
                      ),
                    ],
                  ),
                  if (c.since != null)
                    Text(
                      'Since: ${c.since}',
                      style: const TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  if (!c.onDuty && c.lastRepooled > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        '${c.lastRepooled} stops returned to pool for dispatch',
                        style: const TextStyle(
                          color: ShodashaTheme.warning,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Stops: ${c.stopsToday}/${c.maxStops} · Jars: ${c.jarsAllocated}/${c.maxJars}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: ShodashaTheme.ink,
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
                      backgroundColor: ShodashaTheme.border,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    vtr(
                      'हाथ में: ${rupees(c.cashInHand)}',
                      'Cash in hand: ${rupees(c.cashInHand)}',
                    ),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: ShodashaTheme.blueDark,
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
