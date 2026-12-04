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
    return AppCard(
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
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              StatusPill(
                label: orderStateLabel(order.state),
                tone: tone,
                icon: icon,
              ),
            ],
          ),
          if (order.addressLabel.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                const Icon(
                  Icons.location_on_outlined,
                  size: 16,
                  color: ShodashaTheme.muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    order.addressLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Divider(height: 1, color: ShodashaTheme.border),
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
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Total bill',
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.muted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      order.paymentLabel,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: order.isPaid
                            ? ShodashaTheme.successDark
                            : ShodashaTheme.muted,
                      ),
                    ),
                    if (order.refundPending) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${ordersStringsHi['refundPending']!} • '
                        '${formatRupees(order.refundAmountPaise)}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          color: ShodashaTheme.blue,
                          fontWeight: FontWeight.w600,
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
    // a11y-2: progress announced as one node (step X of 4 + label).
    return Semantics(
      container: true,
      label: 'Order progress: step ${step + 1} of 4, ${_labels[step]}',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ShodashaTheme.surface,
          border: Border.all(color: ShodashaTheme.border),
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        ),
        child: Column(
          children: [
            Row(
              children: [
                for (var i = 0; i < 4; i++) ...[
                  _Dot(filled: i <= step),
                  if (i < 3) _Connector(filled: i < step),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < 4; i++)
                  Expanded(
                    child: Text(
                      _labels[i],
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: i == step
                            ? FontWeight.w800
                            : FontWeight.w500,
                        color: i <= step
                            ? ShodashaTheme.blue
                            : ShodashaTheme.muted,
                      ),
                      textAlign: i == 0
                          ? TextAlign.start
                          : i == 3
                          ? TextAlign.end
                          : TextAlign.center,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.filled});
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: filled ? 'Completed step' : 'Upcoming step',
      child: () {

    return Semantics(
      label: filled ? 'Completed step' : 'Upcoming step',
      child: () {

    // Phase 9 §9.1: the fill change pops (scale) + the check fades in —
    // 200ms, transform + opacity only. Static when reduced motion is on
    // (the color still flips instantly, so state never depends on motion).
    // Active flow color is the brand teal (locked palette v2).
    if (MediaQuery.disableAnimationsOf(context)) {
      return Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: filled ? ShodashaTheme.blue : ShodashaTheme.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: filled ? ShodashaTheme.blue : ShodashaTheme.border,
            width: 2,
          ),
        ),
        child: filled
            ? const Icon(Icons.check, size: 12, color: ShodashaTheme.surface)
            : null,
      );
    }
    return AnimatedScale(
      scale: filled ? 1.0 : 0.8,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: filled ? ShodashaTheme.blue : ShodashaTheme.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: filled ? ShodashaTheme.blue : ShodashaTheme.border,
            width: 2,
          ),
        ),
        child: AnimatedOpacity(
          opacity: filled ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: const Icon(
            Icons.check,
            size: 12,
            color: ShodashaTheme.surface,
          ),
        ),
      ),
    );
      }(),
    );
      }(),
    );
  }
}

class _Connector extends StatelessWidget {
  const _Connector({required this.filled});
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        height: 3,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: filled ? ShodashaTheme.blue : ShodashaTheme.border,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _TrackingSkeleton extends StatelessWidget {
  const _TrackingSkeleton();

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final boxes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _skelBox(72),
        const SizedBox(height: 14),
        _skelBox(132),
        const SizedBox(height: 14),
        _skelBox(88),
        const SizedBox(height: 14),
        _skelBox(80),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: reduceMotion
          ? boxes
          : boxes
                .animate(onPlay: (c) => c.repeat())
                .shimmer(
                  duration: const Duration(milliseconds: 1200),
                  color: const Color(0x88FFFFFF),
                ),
    );
  }

  static Widget _skelBox(double height) => Container(
    height: height,
    decoration: BoxDecoration(
      color: const Color(0xFFE0F2FE).withValues(alpha: 0.75),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
    ),
  );
}

class _WindowCard extends StatelessWidget {
  const _WindowCard({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = order.windowStart;
    final e = order.windowEnd ?? s.add(const Duration(minutes: 30));
    return Container(
      // Donor schedule row — brand tint card, teal accent on the cue,
      // 900-weight time as the value line.
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Row(
        children: [
          const Icon(Icons.schedule, size: 20, color: ShodashaTheme.blue),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ordersStringsHi['windowLabel']!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.blue,
                  ),
                ),
                // F10: date rides with the time — a bare HH:MM hides
                // which day (kal/parson confusion at midnight).
                Text(
                  '${two(s.day)}/${two(s.month)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.ink,
                  ),
                ),
                Text(
                  '${two(s.hour)}:${two(s.minute)} - '
                  '${two(e.hour)}:${two(e.minute)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: ShodashaTheme.ink,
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
    // Single brand treatment (donor status-banner grammar, token
    // palette only): teal for both live states, depth from the icon chip —
    // no out-of-token colors.
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        border: Border.all(
          color: isNext
              ? ShodashaTheme.blue.withValues(alpha: 0.45)
              : ShodashaTheme.border,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isNext ? ShodashaTheme.blue : ShodashaTheme.surface,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isNext ? Icons.local_shipping : Icons.route,
              color: isNext ? ShodashaTheme.surface : ShodashaTheme.blue,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isNext
                      ? 'Next stop is yours'
                      : 'Driver is $stopsAhead stops away',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  isNext
                      ? 'Arriving now · Please keep your empty jar ready'
                      : 'Estimated arrival in ~${stopsAhead * 10}–${stopsAhead * 15} mins · Keep empty jar ready',
                  style: const TextStyle(
                    fontSize: 13,
                    color: ShodashaTheme.ink,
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
  const _RiderCard({required this.order, required this.onCall});
  final Order order;
  final VoidCallback onCall;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        border: Border.all(color: ShodashaTheme.border),
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
      ),
      child: Row(
        children: [
          // Donor tile grammar: tinted icon chip + label/name stack.
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: const BoxDecoration(
              color: Color(0xFFEFF6FF),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.delivery_dining_outlined,
              size: 20,
              color: ShodashaTheme.blue,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ordersStringsHi['riderLabel']!,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                    color: ShodashaTheme.muted,
                  ),
                ),
                Text(
                  order.riderName ?? '',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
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
                  foregroundColor: ShodashaTheme.blue,
                  side: const BorderSide(color: ShodashaTheme.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                ),
                child: Text(ordersStringsHi['callRider']!),
              ),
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
    required this.error,
    required this.onReissue,
  });

  final String state;
  final String? code;
  final DateTime? expiresAt;
  final DateTime now;
  final bool busy;
  final bool showReissue;
  final String? error;
  final VoidCallback onReissue;

  static const _title = 'Delivery code';

  @override
  Widget build(BuildContext context) {
    final active = state == 'active';
    final icon = switch (state) {
      'expired' => Icons.lock_clock_outlined,
      'locked' => Icons.lock_outline,
      'unavailable' => Icons.help_outline,
      'used' => Icons.check_circle_outline,
      _ => Icons.key_outlined,
    };
    final iconColor = switch (state) {
      'locked' => ShodashaTheme.danger,
      'used' => ShodashaTheme.success,
      'expired' => ShodashaTheme.muted,
      _ => ShodashaTheme.blue,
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
        color: ShodashaTheme.surface,
        border: Border.all(
          color: state == 'locked'
              ? ShodashaTheme.danger.withValues(alpha: 0.35)
              : ShodashaTheme.border,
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
                  color: active ? Color(0xFFEFF6FF) : ShodashaTheme.bg,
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
                        color: active ? ShodashaTheme.muted : ShodashaTheme.ink,
                      ),
                    ),
                    if (support != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        support,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (active && code != null && code!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: ShodashaTheme.bg,
                border: Border.all(color: ShodashaTheme.border),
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
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: ShodashaTheme.blue,
                          letterSpacing: 6,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _secondary(expiresAt, now),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.muted,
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
                  foregroundColor: ShodashaTheme.blue,
                  side: const BorderSide(color: ShodashaTheme.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                ),
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: ShodashaTheme.blue,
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
                const Icon(
                  Icons.error_outline,
                  size: 16,
                  color: ShodashaTheme.danger,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    error!,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: ShodashaTheme.danger,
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
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: ShodashaTheme.muted,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            order.paymentLabel,
            style: TextStyle(
              fontSize: 12,
              color: order.isPaid
                  ? ShodashaTheme.successDark
                  : ShodashaTheme.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (order.paymentsPaise > 0) ...[
            const SizedBox(height: 4),
            Text(
              'Paid ${formatRupees(order.paymentsPaise)} to the vendor — '
              'confirm in the bill',
              style: const TextStyle(
                fontSize: 12,
                color: ShodashaTheme.muted,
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
    final message = offline
        ? 'No internet — showing the last update.'
        : server
        ? 'Server problem — showing the last update.'
        : 'Could not refresh — showing the last update.';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: ShodashaTheme.bg,
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        border: Border.all(color: ShodashaTheme.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.history, size: 18, color: ShodashaTheme.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12,
                height: 1.3,
                color: ShodashaTheme.muted,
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
    // Tokens only — neutral ground + red text/border for errors
    // (always paired with copy, never color-alone), brand tint otherwise.
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShodashaTheme.bg,
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusLg),
        border: Border.all(
          color: isError
              ? ShodashaTheme.danger.withValues(alpha: 0.4)
              : ShodashaTheme.border,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: isError ? ShodashaTheme.danger : ShodashaTheme.blue,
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
                color: ShodashaTheme.greenSoft,
                borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                border: Border.all(color: ShodashaTheme.greenBorder),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.star_rounded,
                    size: 20,
                    color: ShodashaTheme.successDark,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      order.stars == null
                          ? 'Thanks for rating this delivery.'
                          : 'You rated this delivery ${order.stars}/5.',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.successDark,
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
