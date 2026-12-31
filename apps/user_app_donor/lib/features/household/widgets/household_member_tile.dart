import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../../shared/ui/app_card.dart';
import '../../../shared/ui/status_pill.dart';
import '../model/household_models.dart';

class HouseholdMemberTile extends StatelessWidget {
  const HouseholdMemberTile({
    super.key,
    required this.member,
    required this.busy,
    required this.onToggleRole,
    required this.onRemove,
  });

  final HouseholdMember member;
  final bool busy;
  final VoidCallback onToggleRole;
  final VoidCallback onRemove;

  String _expiryLabel() {
    final raw = member.inviteExpiresAt;
    if (raw == null || raw.isEmpty) return 'Invite Pending';
    final dt = DateTime.tryParse(raw)?.toUtc();
    if (dt == null) return 'Invite Pending';
    final hours = dt.difference(DateTime.now().toUtc()).inHours;
    if (hours <= 0) return 'Invite Pending';
    return 'Invite Pending · ${hours}h left';
  }

  @override
  Widget build(BuildContext context) {
    final title = member.name.isNotEmpty
        ? member.name
        : (member.isPending ? 'Invited member' : 'Family member');
    final nextRoleLabel = member.role == HouseholdRole.manager
        ? 'Make Receiver'
        : 'Make Co-Manager';

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        member.phoneMasked.isNotEmpty
                            ? member.phoneMasked
                            : member.phone,
                        style: TextStyle(
                          fontSize: 13,
                          color: ShodashaTheme.mutedOf(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                StatusPill(
                  label: member.isPending ? _expiryLabel() : 'Active',
                  tone: member.isPending
                      ? StatusPillTone.solar
                      : StatusPillTone.success,
                  icon: member.isPending
                      ? Icons.schedule_outlined
                      : Icons.check_circle_outline,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            StatusPill(
              label: member.role.displayLabel,
              tone: member.role == HouseholdRole.manager
                  ? StatusPillTone.info
                  : StatusPillTone.neutral,
              icon: member.role == HouseholdRole.manager
                  ? Icons.manage_accounts_outlined
                  : Icons.inventory_2_outlined,
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: nextRoleLabel,
                    kind: AppButtonKind.secondary,
                    height: 48,
                    onPressed: busy ? null : onToggleRole,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: AppButton(
                    label: member.isPending ? 'Cancel invite' : 'Remove',
                    kind: AppButtonKind.danger,
                    height: 48,
                    onPressed: busy ? null : onRemove,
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
