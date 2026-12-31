// Sync screen: outbox queue + pending badge + per-stop resolve log.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import 'sync_controller.dart';

String _formatQueuedTime(String iso) {
  final dt = DateTime.tryParse(iso);
  if (dt == null) return iso;
  final diff = DateTime.now().toUtc().difference(dt.toUtc());
  if (diff.isNegative || diff.inSeconds < 60) {
    return vtr('अभी-अभी', 'Just now');
  } else if (diff.inMinutes < 60) {
    return vtr('${diff.inMinutes} मिनट पहले', '${diff.inMinutes}m ago');
  } else if (diff.inHours < 24) {
    return vtr('${diff.inHours} घंटे पहले', '${diff.inHours}h ago');
  } else {
    return vtr('${diff.inDays} दिन पहले', '${diff.inDays}d ago');
  }
}

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, required this.controller});

  final SyncController controller;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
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
                VendorPageHeader(
                  title: vtr('सिंक स्थिति', 'Sync Log'),
                  showBack: true,
                ),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(SyncController c) {
    if (!c.loaded) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
        children: const [
          ShimmerSkeleton(height: 54),
          SizedBox(height: 12),
          ShimmerSkeleton(height: 76),
        ],
      );
    }
    if (c.queue.isEmpty && c.rejected.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LiquidGlassIcon(
                icon: Icons.cloud_done_outlined,
                size: 60,
                iconSize: 28,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                vtr('सब सिंक हो चुका है', 'All caught up — nothing pending'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: ShodashaTheme.inkOf(context),
                ),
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
            if (c.result != null) ...[
              LiquidGlassCard(
                tinted: c.tone != SyncResultTone.serverError,
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (c.tone) {
                        SyncResultTone.networkError => Icons.cloud_off_outlined,
                        SyncResultTone.serverError => Icons.error_outline,
                        SyncResultTone.success ||
                        SyncResultTone.none =>
                          Icons.check_circle_outline,
                      },
                      size: 20,
                      color: switch (c.tone) {
                        SyncResultTone.networkError => ShodashaTheme.mutedOf(
                          context,
                        ),
                        SyncResultTone.serverError => ShodashaTheme.dangerInkOf(
                          context,
                        ),
                        SyncResultTone.success ||
                        SyncResultTone.none =>
                          ShodashaTheme.successInkOf(context),
                      },
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        c.result!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            AppGradientButton(
              label: 'Sync now (${c.queue.length})',
              icon: Icons.sync_rounded,
              busy: c.syncing,
              busyLabel: 'Syncing…',
              enabled: !c.syncing && c.queue.isNotEmpty,
              onTap: () => c.syncNow(),
            ),
            const SizedBox(height: AppSpacing.md),
            for (final q in c.queue)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: ShodashaTheme.surfaceOf(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                    side: BorderSide(color: ShodashaTheme.borderOf(context)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    minTileHeight: ShodashaTheme.minTarget,
                    leading: Icon(
                      Icons.pending_outlined,
                      color: ShodashaTheme.successInkOf(context),
                    ),
                    title: Text(
                      'Stop ${q.stopId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${q.triple['fulls_given'] ?? 0} delivered · ${q.triple['empties_back'] ?? 0} returned · ${_formatQueuedTime(q.queuedAtIso)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            for (final r in c.rejected)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: ShodashaTheme.dangerTintOf(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                    side: BorderSide(
                      color: ShodashaTheme.dangerInkOf(
                        context,
                      ).withValues(alpha: 0.3),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    minTileHeight: ShodashaTheme.minTarget,
                    leading: Icon(
                      Icons.error_outline,
                      color: ShodashaTheme.dangerInkOf(context),
                    ),
                    title: Text(
                      'Rejected: ${r['stop_id'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      r['cash_warning'] != null
                          ? '${r['code'] ?? ''} — ${r['message'] ?? ''}\n${r['cash_warning']}'
                          : '${r['code'] ?? ''} — ${r['message'] ?? ''}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final stopId = (r['stop_id'] ?? '').toString();
                        final cashWarning = r['cash_warning']?.toString();
                        final ok = await showConfirmSheet(
                          context: context,
                          title: 'Dismiss rejected update?',
                          message: cashWarning != null && cashWarning.isNotEmpty
                              ? '$cashWarning This will clear it from the failed sync log.'
                              : 'Clear stop $stopId from the failed sync log?',
                          confirmLabel: 'Dismiss',
                          cancelLabel: 'Keep',
                          destructive: true,
                        );
                        if (ok == true) {
                          await c.discardRejected(stopId);
                        }
                      },
                      child: const Text('Dismiss'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
