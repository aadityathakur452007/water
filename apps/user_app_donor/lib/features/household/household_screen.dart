import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../../shared/ui/status_pill.dart';
import 'config/household_strings.dart';
import 'controller/household_controller.dart';
import 'model/household_models.dart';
import 'widgets/appoint_member_sheet.dart';
import 'widgets/household_invite_banner.dart';
import 'widgets/household_member_tile.dart';

class HouseholdScreen extends StatefulWidget {
  const HouseholdScreen({
    super.key,
    required this.controller,
    this.onMembershipChanged,
    this.onSignedOutAfterLeave,
  });

  final HouseholdController controller;
  final Future<void> Function()? onMembershipChanged;
  final Future<void> Function()? onSignedOutAfterLeave;

  @override
  State<HouseholdScreen> createState() => _HouseholdScreenState();
}

class _HouseholdScreenState extends State<HouseholdScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.load();
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _appoint() async {
    final added = await showAppointMemberSheet(
      context,
      controller: widget.controller,
    );
    if (added == true && mounted) {
      showAppToast(context, 'Invite sent', tone: AppToastTone.success);
    }
  }

  Future<void> _toggleRole(HouseholdMember m) async {
    final target = m.role == HouseholdRole.manager
        ? HouseholdRole.receiver
        : HouseholdRole.manager;
    final err = await widget.controller.changeRole(m.id, target);
    if (!mounted) return;
    showAppToast(
      context,
      err ?? 'Updated role to ${target.displayLabel}',
      tone: err != null ? AppToastTone.error : AppToastTone.success,
    );
  }

  Future<void> _removeMember(HouseholdMember m) async {
    final isPending = m.isPending;
    final ok = await showConfirmSheet(
      context: context,
      title: isPending
          ? householdStrings['cancelInviteTitle']!
          : householdStrings['removeTitle']!,
      message: isPending
          ? householdStrings['cancelInviteBody']!
          : householdStrings['removeBody']!,
      confirmLabel: isPending
          ? householdStrings['cancelInviteConfirm']!
          : householdStrings['removeConfirm']!,
      cancelLabel: 'Keep',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final err = isPending
        ? await widget.controller.cancelInvite(m.id)
        : await widget.controller.removeMember(m.id);
    if (!mounted) return;
    showAppToast(
      context,
      err ?? (isPending ? 'Invite cancelled' : 'Member removed'),
      tone: err != null ? AppToastTone.error : AppToastTone.success,
    );
  }

  Future<void> _leaveHousehold() async {
    final ok = await showConfirmSheet(
      context: context,
      title: householdStrings['leaveTitle']!,
      message: householdStrings['leaveBody']!,
      confirmLabel: householdStrings['leaveConfirm']!,
      cancelLabel: 'Stay',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final err = await widget.controller.leaveHousehold();
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, err, tone: AppToastTone.error);
      return;
    }
    showAppToast(context, 'Left household', tone: AppToastTone.info);
    if (widget.onSignedOutAfterLeave != null) {
      await widget.onSignedOutAfterLeave!();
    }
  }

  Future<void> _acceptInvite(PendingHouseholdInvite inv) async {
    final err = await widget.controller.acceptInvite(inv.id);
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, err, tone: AppToastTone.error);
      return;
    }
    await widget.onMembershipChanged?.call();
    if (!mounted) return;
    showAppToast(
      context,
      'Joined ${inv.headName}\'s household',
      tone: AppToastTone.success,
    );
  }

  Future<void> _declineInvite(PendingHouseholdInvite inv) async {
    final ok = await showConfirmSheet(
      context: context,
      title: householdStrings['declineTitle']!,
      message: householdStrings['declineBody']!,
      confirmLabel: householdStrings['declineConfirm']!,
      cancelLabel: 'Keep',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final err = await widget.controller.declineInvite(inv.id);
    if (!mounted) return;
    showAppToast(
      context,
      err ?? 'Invite declined',
      tone: err != null ? AppToastTone.error : AppToastTone.info,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PrimaryScrollController(
      controller: _scrollCtrl,
      child: Scaffold(
        backgroundColor: ShodashaTheme.bgOf(context),
        body: Stack(
          children: [
            const SkyWaterBackdrop(height: 240),
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  SkyWaterPageHeader(
                    title: householdStrings['title']!,
                    showBack: true,
                    trailing: WaterBubbleIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: 'Refresh household',
                      onPressed: () => widget.controller.load(),
                    ),
                  ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: widget.controller,
                      builder: (context, _) {
                        final c = widget.controller;
                        final s = c.state;

                        if (!c.hasLoaded &&
                            (c.status == HouseholdLoadStatus.initial ||
                                c.status == HouseholdLoadStatus.loading)) {
                          return Padding(
                            padding: const EdgeInsets.all(AppSpacing.lg),
                            child: AppStateView.loading(),
                          );
                        }

                        if (!c.hasLoaded &&
                            c.status == HouseholdLoadStatus.error) {
                          return Padding(
                            padding: const EdgeInsets.all(AppSpacing.lg),
                            child: AppStateView.error(
                              title: 'Could not load household',
                              message: c.errorMessage,
                              isNetwork: c.isOffline,
                              onRetry: () => c.load(),
                            ),
                          );
                        }

                        return RefreshIndicator(
                          onRefresh: () => c.load(),
                          child: Scrollbar(
                            controller: _scrollCtrl,
                            child: ListView(
                              controller: _scrollCtrl,
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                AppSpacing.lg,
                                AppSpacing.xs,
                                AppSpacing.lg,
                                BottomPadding.of(context, minimum: 24),
                              ),
                              children: [
                                if (c.status == HouseholdLoadStatus.error &&
                                    c.hasLoaded) ...[
                                  c.isOffline
                                      ? AppBanner.offline(
                                          onRetry: () => c.load(),
                                        )
                                      : AppBanner.stale(
                                          message: c.errorMessage,
                                          onRetry: () => c.load(),
                                        ),
                                  const SizedBox(height: AppSpacing.md),
                                ],
                                if (s.isPendingInvite &&
                                    s.pendingInvite != null) ...[
                                  HouseholdInviteBanner(
                                    invite: s.pendingInvite!,
                                    busy: c.busy,
                                    onAccept: () =>
                                        _acceptInvite(s.pendingInvite!),
                                    onDecline: () =>
                                        _declineInvite(s.pendingInvite!),
                                  ),
                                ] else if (!s.isHead) ...[
                                  _MemberSummaryView(
                                    state: s,
                                    busy: c.busy,
                                    onLeave: _leaveHousehold,
                                  ),
                                ] else ...[
                                  _HeadSummaryCard(state: s),
                                  const SizedBox(height: AppSpacing.lg),
                                  const SectionHeader(title: 'Family members'),
                                  const SizedBox(height: AppSpacing.sm),
                                  if (s.members.isEmpty)
                                    AppStateView.empty(
                                      title: householdStrings['emptyTitle']!,
                                      message: householdStrings['emptyHint']!,
                                      icon: Icons.group_outlined,
                                      actionLabel:
                                          householdStrings['appointCta']!,
                                      onAction: _appoint,
                                    )
                                  else ...[
                                    for (final m in s.members)
                                      HouseholdMemberTile(
                                        member: m,
                                        busy: c.busy,
                                        onToggleRole: () => _toggleRole(m),
                                        onRemove: () => _removeMember(m),
                                      ),
                                    const SizedBox(height: AppSpacing.sm),
                                    if (s.slotsRemaining <= 0)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: AppSpacing.sm,
                                        ),
                                        child: Text(
                                          householdStrings['capReached']!,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: ShodashaTheme.mutedOf(
                                              context,
                                            ),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    AppButton(
                                      label: householdStrings['appointCta']!,
                                      kind: AppButtonKind.primary,
                                      icon: Icons.person_add_alt_1_outlined,
                                      onPressed: s.slotsRemaining > 0 && !c.busy
                                          ? _appoint
                                          : null,
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeadSummaryCard extends StatelessWidget {
  const _HeadSummaryCard({required this.state});

  final HouseholdState state;

  @override
  Widget build(BuildContext context) {
    final ratio = (state.slotsUsed / state.maxTotalPhones).clamp(0.0, 1.0);
    final accent = ShodashaTheme.blueAccentOf(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Single billing & quota entity',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              const StatusPill(
                label: 'Head',
                tone: StatusPillTone.info,
                icon: Icons.verified_user_outlined,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${state.slotsUsed} of ${state.maxTotalPhones} phones used · '
            '${state.slotsRemaining} slots available',
            style: TextStyle(
              fontSize: 13,
              color: ShodashaTheme.mutedOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              backgroundColor: ShodashaTheme.skeletonOf(context),
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberSummaryView extends StatelessWidget {
  const _MemberSummaryView({
    required this.state,
    required this.busy,
    required this.onLeave,
  });

  final HouseholdState state;
  final bool busy;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    final perms = state.isManager
        ? const [
            'View today\'s delivery status, tracking & delivery OTP',
            'Confirm receipt at doorstep',
            'Book extra orders & skip today\'s scheduled plan',
            'Submit support complaints & ratings',
          ]
        : const [
            'View today\'s delivery status, live tracking & delivery OTP',
            'Confirm receipt at doorstep',
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${state.headName ?? 'Household Head'}\'s household',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                  ),
                  StatusPill(
                    label: state.role.displayLabel,
                    tone: StatusPillTone.info,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              for (final p in perms)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 16,
                        color: accent,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          p,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            color: ShodashaTheme.inkSecondaryOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        AppButton(
          label: 'Leave household',
          kind: AppButtonKind.danger,
          icon: Icons.exit_to_app_rounded,
          busy: busy,
          onPressed: busy ? null : onLeave,
        ),
      ],
    );
  }
}
