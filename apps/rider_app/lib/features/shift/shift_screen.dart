import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../legal/privacy_policy_screen.dart';
import '../tracking/permission_primer_sheet.dart';
import '../tracking/tracking_service.dart';

enum DutyToggleState { idle, updating }

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({
    super.key,
    required this.api,
    required this.dutyStatus,
    required this.dutyState,
    required this.summary,
    required this.onToggleDuty,
    required this.onLogout,
    this.tracking,
  });

  final ApiClient api;
  final String dutyStatus;
  final DutyToggleState dutyState;
  final Map<String, dynamic> summary;
  final Future<void> Function() onToggleDuty;
  final VoidCallback onLogout;
  final RiderTrackingController? tracking;

  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  bool _loggingOut = false;
  bool _loggedOut = false;

  Future<void> _confirmDutyChange(BuildContext context) async {
    if (widget.dutyState == DutyToggleState.updating ||
        _loggingOut ||
        _loggedOut) {
      return;
    }
    if (widget.dutyStatus == 'on_duty') {
      final ok = await showConfirmSheet(
        context: context,
        title: 'Go off duty?',
        message: 'You will pause delivery actions until you switch back on duty.',
        confirmLabel: 'Go Off Duty',
        cancelLabel: 'Stay On Duty',
      );
      if (ok != true) return;
    }
    await widget.onToggleDuty();
  }

  Future<void> _confirmLogout(BuildContext context) async {
    if (_loggingOut || _loggedOut) return;
    final ok = await showConfirmSheet(
      context: context,
      title: 'End shift & log out?',
      message: 'Are you sure you want to log out of the rider app?',
      confirmLabel: 'Log Out',
      cancelLabel: 'Stay',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _loggingOut = true);
    await widget.api.logout();
    if (!mounted) return;
    setState(() {
      _loggingOut = false;
      _loggedOut = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mounted) widget.onLogout();
  }

  @override
  Widget build(BuildContext context) {
    final rider = widget.api.riderUser;
    final riderName = rider?['name']?.toString() ?? 'Rider';
    final phone = rider?['phone']?.toString() ?? '';
    final isOnDuty = widget.dutyStatus == 'on_duty';
    final updating = widget.dutyState == DutyToggleState.updating;

    final total = widget.summary['total'] as int? ?? 0;
    final delivered = widget.summary['delivered'] as int? ?? 0;
    final pending = widget.summary['pending'] as int? ?? 0;
    final cashCollectedPaise = widget.summary['cash_collected_today'] as int? ?? 0;

    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RiderPageHeader(
                      title: 'Shift & account',
                      subtitle: riderName,
                    ),
                    Expanded(
                      child: Scrollbar(
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            0,
                            24,
                            64 + MediaQuery.viewPaddingOf(context).bottom + 24,
                          ),
                          children: [
                            LiquidGlassCard(
                              tinted: true,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      LiquidGlassIcon(
                                        icon: isOnDuty
                                            ? Icons.two_wheeler_rounded
                                            : Icons.pause_circle_outline_rounded,
                                        color: isOnDuty
                                            ? ShodashaTheme.blue
                                            : ShodashaTheme.warning,
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              isOnDuty
                                                  ? 'On duty'
                                                  : 'Off duty',
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w700,
                                                color: ShodashaTheme.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              isOnDuty
                                                  ? 'Ready to deliver today’s stops'
                                                  : 'Delivery actions are paused',
                                              style: const TextStyle(
                                                fontSize: 13,
                                                color: ShodashaTheme.muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.lg),
                                  if (isOnDuty)
                                    AppButton(
                                      label: 'Go Off Duty',
                                      kind: AppButtonKind.secondary,
                                      busy: updating,
                                      busyLabel: 'Going off duty…',
                                      onPressed: updating
                                          ? null
                                          : () => _confirmDutyChange(context),
                                    )
                                  else
                                    AppGradientButton(
                                      label: 'Start Duty',
                                      icon: Icons.play_arrow_rounded,
                                      busy: updating,
                                      busyLabel: 'Starting duty…',
                                      onTap: updating
                                          ? null
                                          : () => _confirmDutyChange(context),
                                    ),
                                ],
                              ),
                            ),

                            if (widget.tracking != null) ...[
                              const SectionHeader(title: 'Location sharing'),
                              TrackingStatusCard(tracking: widget.tracking!),
                            ],
                            const SectionHeader(title: "Today's progress"),
                            LiquidGlassCard(
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Total stops',
                                          value: '$total',
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Delivered',
                                          value: '$delivered',
                                          accent: ShodashaTheme.blueDark,
                                        ),
                                      ),
                                      Expanded(
                                        child: _StatCell(
                                          label: 'Pending',
                                          value: '$pending',
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 20),
                                  Row(
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'Cash collected today',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: ShodashaTheme.muted,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      DewFlow(
                                        value: (cashCollectedPaise / 100).round(),
                                        format: (v) => '₹$v',
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: ShodashaTheme.ink,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),

                            const SectionHeader(title: 'Account'),
                            LiquidGlassCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      const LiquidGlassIcon(
                                        icon: Icons.person_outline_rounded,
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              riderName,
                                              style: const TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w700,
                                                color: ShodashaTheme.ink,
                                              ),
                                            ),
                                            if (phone.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                phone,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  color: ShodashaTheme.muted,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.lg),
                                  AppButton(
                                    label: 'Privacy & Account Deletion',
                                    kind: AppButtonKind.secondary,
                                    icon: Icons.privacy_tip_outlined,
                                    onPressed: (_loggingOut || _loggedOut)
                                        ? null
                                        : () => PrivacyPolicyScreen.open(
                                            context,
                                            onRequestDeletion:
                                                widget.api.requestAccountDeletion,
                                            onDeleted: widget.onLogout,
                                          ),
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  AppButton(
                                    label: 'Log Out',
                                    kind: AppButtonKind.danger,
                                    icon: Icons.logout_rounded,
                                    busy: _loggingOut,
                                    success: _loggedOut,
                                    busyLabel: 'Logging out…',
                                    successLabel: 'Logged out',
                                    onPressed: (_loggingOut || _loggedOut)
                                        ? null
                                        : () => _confirmLogout(context),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.label,
    required this.value,
    this.accent,
  });

  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: accent ?? ShodashaTheme.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ShodashaTheme.muted,
          ),
        ),
      ],
    );
  }
}
