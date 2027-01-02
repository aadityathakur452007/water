part of '../tracking_screen.dart';

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.order});
  final Order order;

  (StatusPillTone, IconData) get _tone => switch (order.state) {
    OrderState.delivered => (
      StatusPillTone.success,
      Icons.check_circle_outline,
    ),
    OrderState.cancelled => (StatusPillTone.neutral, Icons.block_outlined),
    OrderState.rejected ||
    OrderState.failed => (StatusPillTone.danger, Icons.error_outline),
    OrderState.dispatched || OrderState.assigned => (
      StatusPillTone.warning,
      Icons.local_shipping_outlined,
    ),
    _ => (StatusPillTone.info, Icons.schedule_outlined),
  };

  @override
  Widget build(BuildContext context) {
    final (tone, icon) = _tone;
    final title = order.itemSummary.isEmpty
        ? 'Order #${order.id}'
        : order.itemSummary;
    final muted = ShodashaTheme.mutedOf(context);
    return LayeredGlassSurface(
      accentGlow: true,
      padding: const EdgeInsets.all(AppGrid.x2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ShodashaType.bodyBoldOf(context),
                ),
              ),
              const SizedBox(width: AppGrid.x1),
              StatusPill(
                label: orderStateLabel(order.state),
                tone: tone,
                icon: icon,
              ),
            ],
          ),
          if (order.addressLabel.isNotEmpty) ...[
            const SizedBox(height: AppGrid.x1),
            Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 16,
                  color: muted,
                ),
                const SizedBox(width: AppGrid.iconGap),
                Expanded(
                  child: Text(
                    order.addressLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ShodashaType.micro.copyWith(color: muted),
                  ),
                ),
              ],
            ),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppGrid.x2),
            child: Divider(height: 1, color: ShodashaTheme.borderOf(context)),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatRupees(order.totalPaise),
                      style: ShodashaType.titleOf(context).copyWith(
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: AppGrid.iconGap),
                    Text(
                      'Total bill',
                      style: ShodashaType.micro.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppGrid.x1),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      order.paymentLabel,
                      textAlign: TextAlign.right,
                      style: ShodashaType.micro.copyWith(
                        fontWeight: FontWeight.w700,
                        color: order.isPaid
                            ? ShodashaTheme.successInkOf(context)
                            : muted,
                      ),
                    ),
                    if (order.refundPending) ...[
                      const SizedBox(height: AppGrid.iconGap),
                      Text(
                        '${ordersStringsHi['refundPending']!} • '
                        '${formatRupees(order.refundAmountPaise)}',
                        textAlign: TextAlign.right,
                        style: ShodashaType.micro.copyWith(
                          color: ShodashaTheme.blueAccentOf(context),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Custom 4-step tracker: solid dots + solid connectors (flat, no shadows).
class FourStepTracker extends StatelessWidget {
  const FourStepTracker({super.key, required this.step});
  final int step;

  @override
  Widget build(BuildContext context) => _FourStepTracker(step: step);
}

class _FourStepTracker extends StatelessWidget {
  const _FourStepTracker({required this.step});
  final int step;

  static const _labels = ['Confirmed', 'Packed', 'On the way', 'Delivered'];

  @override
  Widget build(BuildContext context) {
    final clamped = step.clamp(0, _labels.length - 1);
    return Semantics(
      container: true,
      label: 'Order progress: step ${clamped + 1} of 4, ${_labels[clamped]}',
      child: LiquidGlassCard(
        outerRadius: ShodashaTheme.radiusLg,
        padding: const EdgeInsets.all(16),
        child: DewPipeline(
          at: clamped + 1,
          working: false,
          tone: AppGlassTone.blue,
          stages: const [
            DewStage(
              id: 'confirmed',
              label: 'Confirmed',
              icon: Icons.verified_outlined,
            ),
            DewStage(
              id: 'packed',
              label: 'Packed',
              icon: Icons.inventory_2_outlined,
            ),
            DewStage(
              id: 'transit',
              label: 'On the way',
              icon: Icons.local_shipping_outlined,
            ),
            DewStage(
              id: 'delivered',
              label: 'Delivered',
              icon: Icons.water_drop_rounded,
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackingSkeleton extends StatelessWidget {
  const _TrackingSkeleton();

  @override
  Widget build(BuildContext context) {
    final boxes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _skelBox(context, 72),
        const SizedBox(height: 14),
        _skelBox(context, 132),
        const SizedBox(height: 14),
        _skelBox(context, 88),
        const SizedBox(height: 14),
        _skelBox(context, 80),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: boxes,
    );
  }

  static Widget _skelBox(BuildContext context, double height) => Container(
    height: height,
    decoration: BoxDecoration(
      color: ShodashaTheme.skeletonOf(context),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: ShodashaTheme.borderOf(context)),
    ),
  );
}

class _WindowCard extends StatelessWidget {
  const _WindowCard({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = order.windowStart.toLocal();
    final e =
        (order.windowEnd ?? order.windowStart.add(const Duration(minutes: 30)))
            .toLocal();
    final accent = ShodashaTheme.blueAccentOf(context);
    final ink = ShodashaTheme.inkOf(context);
    return Container(
      // Donor schedule row — brand tint card, teal accent on the cue,
      // 900-weight time as the value line.
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.softBlueTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule, size: 20, color: accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ordersStringsHi['windowLabel']!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                // F10: date rides with the time — a bare HH:MM hides
                // which day (kal/parson confusion at midnight).
                Text(
                  '${two(s.day)}/${two(s.month)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                Text(
                  '${two(s.hour)}:${two(s.minute)} - '
                  '${two(e.hour)}:${two(e.minute)}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ink,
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

class _LiveStopsAheadBanner extends StatelessWidget {
  const _LiveStopsAheadBanner({required this.stopsAhead, required this.order});

  final int stopsAhead;
  final Order order;

  @override
  Widget build(BuildContext context) {
    final isNext = stopsAhead == 0;
    final accent = ShodashaTheme.blueAccentOf(context);
    return LayeredGlassSurface(
      borderRadius: AppGrid.rCard,
      blurSigma: 16,
      fillAlpha: 0.76,
      accentGlow: isNext,
      padding: const EdgeInsets.all(AppGrid.x2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(AppGrid.x1),
            decoration: BoxDecoration(
              color: isNext
                  ? ShodashaTheme.blue
                  : ShodashaTheme.surfaceElevatedOf(context)
                      .withValues(alpha: 0.9),
              shape: BoxShape.circle,
              boxShadow: ShodashaTheme.subtleCardShadow,
            ),
            child: Icon(
              isNext ? Icons.local_shipping_rounded : Icons.route_rounded,
              color: isNext ? Colors.white : accent,
              size: 20,
            ),
          ),
          const SizedBox(width: AppGrid.x2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isNext ? 'Next stop is yours' : 'Driver is $stopsAhead stops away',
                  style: ShodashaType.titleOf(context),
                ),
                const SizedBox(height: AppGrid.iconGap),
                Text(
                  isNext
                      ? 'Arriving now · Please keep your empty jar ready'
                      : 'Estimated arrival in ~${stopsAhead * 10}–${stopsAhead * 15} mins · Keep empty jar ready',
                  style: ShodashaType.bodyOf(context).copyWith(
                    color: ShodashaTheme.inkSecondaryOf(context),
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

class _RiderCard extends StatelessWidget {
  const _RiderCard({
    required this.order,
    required this.onCall,
    this.liveFreshness,
    this.liveAgeSeconds,
    this.liveLat,
    this.liveLng,
    this.liveTrail = const [],
    this.liveHeadingDeg,
    this.liveSpeedMps,
    this.destinationLat,
    this.destinationLng,
    this.rasterTileUrl,
  });
  final Order order;
  final VoidCallback onCall;
  final String? liveFreshness;
  final int? liveAgeSeconds;
  final double? liveLat;
  final double? liveLng;
  final List<LatLng> liveTrail;
  final double? liveHeadingDeg;
  final double? liveSpeedMps;
  final double? destinationLat;
  final double? destinationLng;
  final String? rasterTileUrl;

  String? get _freshnessText {
    final age = liveAgeSeconds;
    if (liveFreshness == 'live') {
      final base = (liveSpeedMps != null && liveSpeedMps! >= 0.8)
          ? 'On the way'
          : 'Delivering nearby';
      return age == null || age < 20 ? base : '$base · updated ${age}s ago';
    }
    if (liveFreshness == 'stale' || liveFreshness == 'offline') {
      if (age == null) return 'Low signal · Updating soon';
      if (age < 60) return 'Low signal · ${age}s ago';
      final mins = (age / 60).floor();
      return 'Low signal · ${mins}m ago';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final liveLabel = _freshnessText;
    final showMap =
        liveLat != null &&
        liveLng != null &&
        (liveFreshness == 'live' || liveFreshness == 'stale');
    final accent = ShodashaTheme.blueAccentOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showMap) ...[
            _LiveRiderMapCard(
              riderLat: liveLat!,
              riderLng: liveLng!,
              trail: liveTrail,
              headingDeg: liveHeadingDeg ?? 0.0,
              destinationLat: destinationLat,
              destinationLng: destinationLng,
              rasterTileUrl: rasterTileUrl,
              isLive: liveFreshness == 'live',
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Row(
            children: [
          // Donor tile grammar: tinted icon chip + label/name stack.
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: ShodashaTheme.softBlueTintOf(context),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.delivery_dining_outlined,
              size: 20,
              color: accent,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ordersStringsHi['riderLabel']!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                    color: muted,
                  ),
                ),
                Text(
                  order.riderName ?? '',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                if (liveLabel != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      liveLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: liveFreshness == 'live'
                            ? accent
                            : ShodashaTheme.warningInkOf(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (order.riderPhone != null)
            SizedBox(
              height: ShodashaTheme.minTarget,
              child: OutlinedButton(
                onPressed: onCall,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: ShodashaTheme.borderOf(context)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                ),
                child: Text(ordersStringsHi['callRider']!),
              ),
            ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeliveryCodeCard extends StatelessWidget {
  const _DeliveryCodeCard({
    required this.state,
    required this.code,
    required this.expiresAt,
    required this.now,
    required this.busy,
    required this.showReissue,
    this.isExtraJarOrder = false,
    this.itemSummary = '',
    required this.error,
    required this.onReissue,
  });

  final String state;
  final String? code;
  final DateTime? expiresAt;
  final DateTime now;
  final bool busy;
  final bool showReissue;
  final bool isExtraJarOrder;
  final String itemSummary;
  final String? error;
  final VoidCallback onReissue;

  static const _title = 'Delivery code';

  @override
  Widget build(BuildContext context) {
    final active = state == 'active';
    final accent = ShodashaTheme.blueAccentOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final successInk = ShodashaTheme.successInkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final ink = ShodashaTheme.inkOf(context);
    final border = ShodashaTheme.borderOf(context);
    final icon = switch (state) {
      'expired' => Icons.lock_clock_outlined,
      'locked' => Icons.lock_outline,
      'unavailable' => Icons.help_outline,
      'used' => Icons.check_circle_outline,
      _ => Icons.key_outlined,
    };
    final iconColor = switch (state) {
      'locked' => dangerInk,
      'used' => successInk,
      'expired' => muted,
      _ => accent,
    };
    final headline = switch (state) {
      'expired' => 'Code expired',
      'locked' => 'Too many wrong attempts',
      'unavailable' => 'Code unavailable',
      'used' => 'Delivery complete · Code verified',
      _ => _title,
    };
    final support = switch (state) {
      'expired' => 'This code can no longer be used. Get a new one.',
      'locked' => 'Code locked after wrong attempts · Request a new code',
      'unavailable' =>
        'We could not find a code for this delivery. Get a new one.',
      'used' => 'The rider completed this delivery with your code.',
      _ => null,
    };

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(
          color: state == 'locked'
              ? dangerInk.withValues(alpha: 0.4)
              : border,
        ),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: active
                      ? ShodashaTheme.softBlueTintOf(context)
                      : ShodashaTheme.bgOf(context),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        fontSize: active ? 11 : 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: active ? 0.5 : 0,
                        color: active ? muted : ink,
                      ),
                    ),
                    if (support != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        support,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (active && code != null && code!.isNotEmpty) ...[
            if (isExtraJarOrder) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ShodashaTheme.warningTintOf(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: ShodashaTheme.warningInkOf(context)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  'Did you order extra water jars? Share this OTP ONLY if you requested ${itemSummary.isEmpty ? 'extra 20L jars' : itemSummary}.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    color: ShodashaTheme.warningInkOf(context),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: ShodashaTheme.bgOf(context),
                border: Border.all(color: border),
                borderRadius: BorderRadius.circular(ShodashaTheme.radius / 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    label:
                        'Delivery code ${code!.split('').join(' ')}. '
                        'Tell this code to the rider at delivery.',
                    child: ExcludeSemantics(
                      child: Text(
                        code!,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: accent,
                          letterSpacing: 6,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _secondary(expiresAt, now),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (showReissue) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: ShodashaTheme.minTarget,
              child: OutlinedButton.icon(
                onPressed: busy ? null : onReissue,
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                ),
                icon: busy
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(
                  busy ? 'Getting a new code…' : 'Get new code',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 16,
                  color: dangerInk,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    error!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: dangerInk,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Minute precision is enough for a 24h code; the screen recomputes on
  /// resume and on the 30s rollover tick.
  static String _secondary(DateTime? expiresAt, DateTime now) {
    if (expiresAt == null) return 'Rider will ask at delivery.';
    final left = expiresAt.difference(now);
    if (left.isNegative) return 'Expiring now…';
    if (left.inHours >= 1) {
      return 'Expires in ${left.inHours}h ${left.inMinutes % 60}m';
    }
    if (left.inMinutes >= 1) return 'Expires in ${left.inMinutes}m';
    return 'Expires in under a minute';
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow({required this.order, required this.onOpen});
  final Order order;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = ShodashaTheme.mutedOf(context);
    return AppCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${ordersStringsHi['viewBill']!} • '
                  '${formatRupees(order.totalPaise)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: muted,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            order.paymentLabel,
            style: TextStyle(
              fontSize: 12,
              color: order.isPaid ? ShodashaTheme.successInkOf(context) : muted,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (order.paymentsPaise > 0) ...[
            const SizedBox(height: 4),
            Text(
              'Paid ${formatRupees(order.paymentsPaise)} to the vendor — '
              'confirm in the bill',
              style: TextStyle(
                fontSize: 12,
                color: muted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StaleBanner extends StatelessWidget {
  const _StaleBanner({
    required this.offline,
    required this.server,
    required this.busy,
    required this.onRetry,
  });

  final bool offline;
  final bool server;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final muted = ShodashaTheme.mutedOf(context);
    final message = offline
        ? 'No internet — showing the last update.'
        : server
        ? 'Server problem — showing the last update.'
        : 'Could not refresh — showing the last update.';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: ShodashaTheme.bgOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Row(
        children: [
          Icon(Icons.history, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: muted,
              ),
            ),
          ),
          TextButton(
            onPressed: busy ? null : onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _FlatBanner extends StatelessWidget {
  const _FlatBanner({required this.text, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShodashaTheme.bgOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        border: Border.all(
          color: isError
              ? dangerInk.withValues(alpha: 0.4)
              : ShodashaTheme.borderOf(context),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: isError ? dangerInk : accent,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// Visibility-matrix actions (single place so list + detail stay consistent).
class _ActionsFor extends StatelessWidget {
  const _ActionsFor({
    required this.order,
    required this.busy,
    required this.onCancel,
    required this.onReschedule,
    required this.onWhatsApp,
    required this.onRate,
    required this.onCall,
    this.onSupport,
  });

  final Order order;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onReschedule;
  final VoidCallback onWhatsApp;
  final VoidCallback onRate;
  final VoidCallback onCall;
  final VoidCallback? onSupport;

  @override
  Widget build(BuildContext context) {
    if (order.canCancel || order.canReschedule) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final stack = constraints.maxWidth < 380;
          final cancel = order.canCancel
              ? AppButton(
                  label: 'Cancel',
                  kind: AppButtonKind.secondary,
                  onPressed: busy ? null : onCancel,
                )
              : null;
          final reschedule = order.canReschedule
              ? _BlueGradientButton(
                  label: 'Reschedule',
                  onPressed: busy ? null : onReschedule,
                )
              : null;
          if (stack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?cancel,
                if (cancel != null && reschedule != null)
                  const SizedBox(height: AppSpacing.sm),
                ?reschedule,
              ],
            );
          }
          return Row(
            children: [
              if (cancel != null) Expanded(child: cancel),
              if (cancel != null && reschedule != null)
                const SizedBox(width: AppSpacing.sm),
              if (reschedule != null) Expanded(child: reschedule),
            ],
          );
        },
      );
    }
    if (order.showWhatsAppOnly) {
      return _BlueGradientButton(
        label: ordersStringsHi['whatsappHelp']!,
        onPressed: onWhatsApp,
      );
    }
    if (order.showHelpRow) {
      final hasPhone = (order.riderPhone ?? '').trim().isNotEmpty;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final call = AppButton(
                label: ordersStringsHi['callRider']!,
                kind: AppButtonKind.secondary,
                icon: Icons.call_outlined,
                onPressed: hasPhone ? onCall : null,
              );
              final whatsapp = AppButton(
                label: 'WhatsApp',
                kind: AppButtonKind.secondary,
                icon: Icons.chat_outlined,
                onPressed: onWhatsApp,
              );
              if (constraints.maxWidth < 380) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    call,
                    const SizedBox(height: AppSpacing.sm),
                    whatsapp,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: call),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: whatsapp),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          if (order.rated)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: ShodashaTheme.successTintOf(context),
                borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                border: Border.all(
                  color: ShodashaTheme.successInkOf(context).withValues(
                    alpha: 0.4,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.star_rounded,
                    size: 20,
                    color: ShodashaTheme.successInkOf(context),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      order.stars == null
                          ? 'Thanks for rating this delivery.'
                          : 'You rated this delivery ${order.stars}/5.',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.successInkOf(context),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            _BlueGradientButton(
              label: ordersStringsHi['rateTitle']!,
              onPressed: busy ? null : onRate,
            ),
        ],
      );
    }
    if (order.state == OrderState.rejected ||
        order.state == OrderState.failed ||
        order.state == OrderState.cancelled) {
      final support = onSupport ?? onWhatsApp;
      return AppButton(
        label: order.state == OrderState.cancelled
            ? 'Need help with this order?'
            : 'Talk to support',
        kind: AppButtonKind.secondary,
        icon: Icons.support_agent_outlined,
        onPressed: support,
      );
    }
    return const SizedBox.shrink();
  }
}

class _LiveRiderMapCard extends StatefulWidget {
  const _LiveRiderMapCard({
    required this.riderLat,
    required this.riderLng,
    this.trail = const [],
    required this.headingDeg,
    required this.isLive,
    this.destinationLat,
    this.destinationLng,
    this.rasterTileUrl,
  });

  final double riderLat;
  final double riderLng;
  final List<LatLng> trail;
  final double headingDeg;
  final bool isLive;
  final double? destinationLat;
  final double? destinationLng;
  final String? rasterTileUrl;

  @override
  State<_LiveRiderMapCard> createState() => _LiveRiderMapCardState();
}

class _LiveRiderMapCardState extends State<_LiveRiderMapCard>
    with SingleTickerProviderStateMixin {
  static const String _defaultTileUrl =
      'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';
  static const String _osmFallbackTileUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  final MapController _mapCtrl = MapController();
  final NetworkTileProvider _tileProvider = NetworkTileProvider(
    cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
      maxCacheSize: 200 * 1024 * 1024,
      overrideFreshAge: const Duration(days: 7),
    ),
  );

  late final AnimationController _animCtrl;
  late LatLng _fromPos;
  late LatLng _toPos;
  late double _fromDeg;
  late double _toDeg;
  bool _followRider = true;
  bool _didInitialFit = false;
  bool _useOsmFallback = false;

  @override
  void initState() {
    super.initState();
    _fromPos = LatLng(widget.riderLat, widget.riderLng);
    _toPos = _fromPos;
    _fromDeg = widget.headingDeg;
    _toDeg = widget.headingDeg;
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fitRouteOnce();
    });
  }

  @override
  void didUpdateWidget(covariant _LiveRiderMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPos = LatLng(widget.riderLat, widget.riderLng);
    final nextDeg = widget.headingDeg;
    if (nextPos != _toPos || nextDeg != _toDeg) {
      final t = Curves.easeOutCubic.transform(_animCtrl.value);
      _fromPos = _interpPos(_fromPos, _toPos, t);
      _fromDeg = _interpDeg(_fromDeg, _toDeg, t);
      _toPos = nextPos;
      _toDeg = nextDeg;
      _animCtrl.forward(from: 0);
      if (_followRider) {
        _mapCtrl.move(_toPos, math.max(_mapCtrl.camera.zoom, 15.0));
      }
    }
    if (!_didInitialFit &&
        widget.destinationLat != null &&
        widget.destinationLng != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitRouteOnce();
      });
    }
  }

  void _fitRouteOnce() {
    final dlat = widget.destinationLat;
    final dlng = widget.destinationLng;
    if (dlat == null || dlng == null) return;
    _didInitialFit = true;
    final bounds = LatLngBounds.fromPoints([_toPos, LatLng(dlat, dlng)]);
    _mapCtrl.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(36)),
    );
  }

  void _recenter() {
    setState(() => _followRider = true);
    final dlat = widget.destinationLat;
    final dlng = widget.destinationLng;
    if (dlat != null && dlng != null) {
      final bounds = LatLngBounds.fromPoints([_toPos, LatLng(dlat, dlng)]);
      _mapCtrl.fitCamera(
        CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(36)),
      );
    } else {
      _mapCtrl.move(_toPos, 15.5);
    }
  }

  static LatLng _interpPos(LatLng a, LatLng b, double t) => LatLng(
    a.latitude + (b.latitude - a.latitude) * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );

  static double _interpDeg(double a, double b, double t) {
    final diff = ((b - a + 540) % 360) - 180;
    return (a + diff * t) % 360;
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    _tileProvider.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tileUrl =
        (widget.rasterTileUrl != null && widget.rasterTileUrl!.trim().isNotEmpty)
        ? widget.rasterTileUrl!.trim()
        : _defaultTileUrl;
    final hasDest =
        widget.destinationLat != null && widget.destinationLng != null;
    final destPoint = hasDest
        ? LatLng(widget.destinationLat!, widget.destinationLng!)
        : null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppGrid.rCard),
      child: SizedBox(
        height: 224,
        child: AnimatedBuilder(
          animation: _animCtrl,
          builder: (context, _) {
            final t = Curves.easeOutCubic.transform(_animCtrl.value);
            final riderPos = _interpPos(_fromPos, _toPos, t);
            final headingRad = _interpDeg(_fromDeg, _toDeg, t) * math.pi / 180.0;

            return Stack(
              children: [
                FlutterMap(
                  mapController: _mapCtrl,
                  options: MapOptions(
                    initialCenter: _toPos,
                    initialZoom: 15,
                    onMapEvent: (ev) {
                      if (ev.source == MapEventSource.dragStart ||
                          ev.source == MapEventSource.onDrag ||
                          ev.source == MapEventSource.doubleTap ||
                          ev.source == MapEventSource.scrollWheel) {
                        if (_followRider) {
                          setState(() => _followRider = false);
                        }
                      }
                    },
                  ),
                  children: [
                    TileLayer(
                      key: ValueKey('cust-tiles-$_useOsmFallback'),
                      urlTemplate: _useOsmFallback ? _osmFallbackTileUrl : tileUrl,
                      userAgentPackageName: 'com.shodasha.shodasha_donor',
                      errorTileCallback: (_, _, _) {
                        if (!_useOsmFallback && mounted) {
                          setState(() => _useOsmFallback = true);
                        }
                      },
                      tileProvider: _tileProvider,
                    ),
                    if (widget.trail.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: [...widget.trail, riderPos],
                            color: ShodashaTheme.blueAccentOf(context),
                            strokeWidth: 4.5,
                          ),
                        ],
                      ),
                    if (destPoint != null)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: [riderPos, destPoint],
                            color: ShodashaTheme.blue.withValues(alpha: 0.72),
                            strokeWidth: 3.5,
                            pattern: StrokePattern.dashed(
                              segments: const [8, 6],
                            ),
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (destPoint != null)
                          Marker(
                            point: destPoint,
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            child: Container(
                              decoration: BoxDecoration(
                                color: ShodashaTheme.emeraldDark,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black26,
                                    blurRadius: 4,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.home_rounded,
                                color: Colors.white,
                                size: 17,
                              ),
                            ),
                          ),
                        Marker(
                          point: riderPos,
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              if (widget.isLive)
                                Transform.rotate(
                                  angle: headingRad,
                                  child: Transform.translate(
                                    offset: const Offset(0, -24),
                                    child: const Icon(
                                      Icons.navigation_rounded,
                                      size: 13,
                                      color: ShodashaTheme.blueDark,
                                    ),
                                  ),
                                ),
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: widget.isLive
                                      ? ShodashaTheme.blue
                                      : ShodashaTheme.warning,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black26,
                                      blurRadius: 5,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.two_wheeler_rounded,
                                  color: Colors.white,
                                  size: 19,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  left: 8,
                  bottom: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ShodashaTheme.surfaceOf(context)
                          .withValues(alpha: 0.88),
                      borderRadius: const BorderRadius.all(Radius.circular(4)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        '© OpenStreetMap · CARTO',
                        style: TextStyle(
                          fontSize: 10,
                          color: ShodashaTheme.mutedOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Semantics(
                    button: true,
                    label: 'Recenter map on rider',
                    child: Material(
                      color: ShodashaTheme.surfaceOf(context)
                          .withValues(alpha: 0.94),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                        side: BorderSide(color: ShodashaTheme.borderOf(context)),
                      ),
                      child: InkWell(
                        onTap: _recenter,
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.my_location_rounded,
                                size: 14,
                                color: ShodashaTheme.blueAccentOf(context),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Center',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: ShodashaTheme.inkOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
