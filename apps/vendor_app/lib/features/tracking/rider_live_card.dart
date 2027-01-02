import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'tracking_models.dart';

Color freshnessColor(VendorRiderFreshness f) => switch (f) {
      VendorRiderFreshness.live => ShodashaTheme.emeraldDark,
      VendorRiderFreshness.stale => ShodashaTheme.warning,
      VendorRiderFreshness.offline => ShodashaTheme.danger,
      VendorRiderFreshness.stopped || VendorRiderFreshness.idle => ShodashaTheme.muted,
    };

Color freshnessColorOf(BuildContext context, VendorRiderFreshness f) =>
    switch (f) {
      VendorRiderFreshness.live => ShodashaTheme.successInkOf(context),
      VendorRiderFreshness.stale => ShodashaTheme.warningInkOf(context),
      VendorRiderFreshness.offline => ShodashaTheme.dangerInkOf(context),
      VendorRiderFreshness.stopped || VendorRiderFreshness.idle =>
        ShodashaTheme.mutedOf(context),
    };

String riderActivityLabel(VendorLiveRider rider) => switch (rider.freshness) {
      VendorRiderFreshness.live => (rider.speedMps ?? 0) >= 0.8
          ? 'On the way'
          : (rider.pendingStops > 0 ? 'Delivering nearby' : 'Ready'),
      VendorRiderFreshness.stale => 'Low signal · ${rider.ageLabel}',
      VendorRiderFreshness.offline => 'Low signal · ${rider.ageLabel}',
      VendorRiderFreshness.stopped => 'Off duty',
      VendorRiderFreshness.idle => 'Waiting',
    };

String freshnessLabel(VendorRiderFreshness f, {VendorLiveRider? rider}) {
  if (rider != null) return riderActivityLabel(rider);
  return switch (f) {
    VendorRiderFreshness.live => 'On the way',
    VendorRiderFreshness.stale => 'Low signal',
    VendorRiderFreshness.offline => 'Low signal',
    VendorRiderFreshness.stopped => 'Off duty',
    VendorRiderFreshness.idle => 'Waiting',
  };
}

String trackingReasonLabel(String? reason) => switch (reason) {
      'outside_shift_window' => 'Outside shift hours',
      'waiting_for_gps' => 'Starting route',
      'rider_not_armed' => 'Off duty',
      'shift_not_started' => 'Off duty',
      'no_active_stops' => 'Route complete',
      'rider_off_duty' => 'Off duty',
      'tracking_disabled_by_admin' => 'Paused by admin',
      _ => 'Waiting',
    };

class RiderMiniBadge extends StatelessWidget {
  const RiderMiniBadge({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class RiderFreshnessBadge extends StatelessWidget {
  const RiderFreshnessBadge({
    super.key,
    required this.freshness,
    this.rider,
  });

  final VendorRiderFreshness freshness;
  final VendorLiveRider? rider;

  @override
  Widget build(BuildContext context) {
    final c = freshnessColorOf(context, freshness);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            freshnessLabel(freshness, rider: rider),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: c,
            ),
          ),
        ],
      ),
    );
  }
}

class RiderLiveCard extends StatelessWidget {
  const RiderLiveCard({
    super.key,
    required this.rider,
    this.onTap,
    this.compact = false,
  });

  final VendorLiveRider rider;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final speedKmh =
        rider.speedMps != null ? (rider.speedMps! * 3.6).toStringAsFixed(0) : null;
    final statusColor = freshnessColorOf(context, rider.freshness);
    final muted = ShodashaTheme.mutedOf(context);

    return Material(
      color: ShodashaTheme.surfaceOf(context),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        child: Padding(
          padding: EdgeInsets.all(compact ? 12 : 14),
          child: Row(
            children: [
              CircleAvatar(
                radius: compact ? 18 : 20,
                backgroundColor: statusColor.withValues(alpha: 0.14),
                child: Icon(
                  Icons.two_wheeler_rounded,
                  size: compact ? 18 : 20,
                  color: statusColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            rider.riderName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        RiderFreshnessBadge(
                          freshness: rider.freshness,
                          rider: rider,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        rider.ageLabel,
                        '${rider.pendingStops} pending',
                        if (speedKmh != null) '$speedKmh km/h',
                        if (rider.batteryPct != null) '${rider.batteryPct}% bat',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (rider.isMock || rider.trackingReason != null) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (rider.isMock)
                            RiderMiniBadge(
                              label: 'Mock GPS',
                              color: ShodashaTheme.warningInkOf(context),
                            ),
                          if (rider.trackingReason != null)
                            RiderMiniBadge(
                              label: trackingReasonLabel(rider.trackingReason),
                              color: muted,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  color: muted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
