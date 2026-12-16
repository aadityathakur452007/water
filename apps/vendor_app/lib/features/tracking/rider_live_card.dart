import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'tracking_models.dart';

Color freshnessColor(VendorRiderFreshness f) => switch (f) {
      VendorRiderFreshness.live => ShodashaTheme.emeraldDark,
      VendorRiderFreshness.stale => ShodashaTheme.warning,
      VendorRiderFreshness.offline => ShodashaTheme.danger,
      VendorRiderFreshness.stopped || VendorRiderFreshness.idle => ShodashaTheme.muted,
    };

String freshnessLabel(VendorRiderFreshness f) => switch (f) {
      VendorRiderFreshness.live => 'Live',
      VendorRiderFreshness.stale => 'Stale',
      VendorRiderFreshness.offline => 'Offline',
      VendorRiderFreshness.stopped => 'Stopped',
      VendorRiderFreshness.idle => 'Idle',
    };

class RiderFreshnessBadge extends StatelessWidget {
  const RiderFreshnessBadge({super.key, required this.freshness});

  final VendorRiderFreshness freshness;

  @override
  Widget build(BuildContext context) {
    final c = freshnessColor(freshness);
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
            freshnessLabel(freshness),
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
    final statusColor = freshnessColor(rider.freshness);

    return Material(
      color: ShodashaTheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: ShodashaTheme.border),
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
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        RiderFreshnessBadge(freshness: rider.freshness),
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
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: ShodashaTheme.muted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
