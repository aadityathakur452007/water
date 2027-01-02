import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import 'tracking_service.dart';
import 'tracking_state.dart';

Color trackingColor(BuildContext context, RiderTrackingState state) => switch (state) {
      RiderTrackingState.transmitting ||
      RiderTrackingState.gpsAcquired =>
        ShodashaTheme.blueAccentOf(context),
      RiderTrackingState.permissionRequired ||
      RiderTrackingState.locationServicesDisabled ||
      RiderTrackingState.locationStale ||
      RiderTrackingState.connectionInterrupted ||
      RiderTrackingState.reconnecting =>
        ShodashaTheme.warningInkOf(context),
      RiderTrackingState.deliveryCompleted => ShodashaTheme.successInkOf(context),
      _ => ShodashaTheme.mutedOf(context),
    };

IconData trackingIcon(RiderTrackingState state) => switch (state) {
      RiderTrackingState.permissionRequired => Icons.location_disabled_rounded,
      RiderTrackingState.locationServicesDisabled => Icons.gps_off_rounded,
      RiderTrackingState.waitingForGps ||
      RiderTrackingState.reconnecting =>
        Icons.sync_rounded,
      RiderTrackingState.transmitting ||
      RiderTrackingState.gpsAcquired =>
        Icons.my_location_rounded,
      RiderTrackingState.connectionInterrupted => Icons.cloud_off_rounded,
      RiderTrackingState.locationStale => Icons.warning_amber_rounded,
      RiderTrackingState.deliveryCompleted => Icons.check_circle_outline_rounded,
      _ => Icons.pause_circle_outline_rounded,
    };

Future<bool> showLocationPrimerSheet(
  BuildContext context, {
  bool foregroundAlreadyGranted = false,
}) async {
  final res = await showAppSheet<bool>(
    context: context,
    builder: (ctx) => AppSheet(
      title: foregroundAlreadyGranted
          ? 'Allow location all the time (optional)'
          : 'Allow location for deliveries',
      onClose: () => Navigator.of(ctx).pop(false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            foregroundAlreadyGranted
                ? 'Optional: choose "Allow all the time" only if your phone keeps closing the app during a shift. Most riders never need this step.'
                : 'Tap "While using the app" so deliveries can share live GPS and show your route stops on the in-app map.\n'
                    'Sharing works with your screen locked during a shift and stops when your route is done.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: ShodashaTheme.inkSecondaryOf(ctx),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(ctx),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ShodashaTheme.borderOf(ctx)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Battery & privacy promise',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: ShodashaTheme.inkOf(ctx),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '• Stops automatically when all today stops finish.\n'
                  '• Never tracks when you are Off Duty.\n'
                  '• Uses foreground location only on delivery shifts.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: ShodashaTheme.mutedOf(ctx),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AppGradientButton(
            label: foregroundAlreadyGranted
                ? 'Open Location Permission'
                : 'Continue & Allow',
            icon: Icons.my_location_rounded,
            onTap: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    ),
  );
  return res == true;
}

class TrackingStatusCard extends StatelessWidget {
  const TrackingStatusCard({
    super.key,
    required this.tracking,
  });

  final RiderTrackingController tracking;

  Future<void> _fixAction(
    BuildContext context,
    RiderTrackingSnapshot snap,
  ) async {
    if (snap.state == RiderTrackingState.locationServicesDisabled) {
      await tracking.openLocationSettings();
      return;
    }
    if (snap.permissionPermanentlyDenied) {
      await tracking.openAppSettings();
      return;
    }
    final agreed = await showLocationPrimerSheet(
      context,
      foregroundAlreadyGranted: false,
    );
    if (agreed) {
      await tracking.requestPermissionsAndStart();
      if (await tracking.needsBackgroundPermission()) {
        await tracking.requestAlwaysLocationPermission();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tracking,
      builder: (context, _) {
        final snap = tracking.snapshot;
        final col = trackingColor(context, snap.state);

        return LiquidGlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  LiquidGlassIcon(
                    icon: trackingIcon(snap.state),
                    color: col,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          snap.title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.inkOf(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          snap.subtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: ShodashaTheme.mutedOf(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (snap.eligible && snap.pendingStops > 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Location sharing stays on until today\'s deliveries are complete.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
              if (snap.needsAction) ...[
                const SizedBox(height: AppSpacing.md),
                AppButton(
                  label: snap.state ==
                          RiderTrackingState.locationServicesDisabled
                      ? 'Open Location Settings'
                      : snap.permissionPermanentlyDenied
                          ? 'Open App Settings'
                          : 'Enable Location Sharing',
                  kind: AppButtonKind.primary,
                  icon: Icons.settings_outlined,
                  onPressed: () => _fixAction(context, snap),
                ),
              ] else if (!snap.backgroundGranted) ...[
                const SizedBox(height: AppSpacing.sm),
                TextButton.icon(
                  onPressed: () => tracking.requestAlwaysLocationPermission(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, ShodashaTheme.minTarget),
                  ),
                  icon: const Icon(Icons.my_location_rounded, size: 17),
                  label: const Text(
                    'Optional: allow location all the time',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ] else if (!snap.batteryOptimizationIgnored) ...[
                const SizedBox(height: AppSpacing.sm),
                TextButton.icon(
                  onPressed: () =>
                      tracking.requestBatteryOptimizationExemption(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, ShodashaTheme.minTarget),
                  ),
                  icon: const Icon(Icons.battery_saver_rounded, size: 17),
                  label: const Text(
                    'Allow unrestricted battery (keeps GPS live in pocket)',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'On Xiaomi, Oppo, Vivo, Realme or Samsung: also enable Autostart / Unrestricted battery in App Info so delivery tracking never pauses.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class TrackingStatusPill extends StatelessWidget {
  const TrackingStatusPill({
    super.key,
    required this.tracking,
    this.onTap,
  });

  final RiderTrackingController tracking;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tracking,
      builder: (pillContext, _) {
        final snap = tracking.snapshot;
        final col = trackingColor(pillContext, snap.state);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Material(
            color: col.withValues(alpha: 0.10),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: col.withValues(alpha: 0.28)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(trackingIcon(snap.state), size: 17, color: col),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          snap.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: col,
                          ),
                        ),
                      ),
                      if (snap.needsAction)
                        Text(
                          'Fix',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: col,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
