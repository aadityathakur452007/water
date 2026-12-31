import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../../shared/ui/app_card.dart';
import '../../../shared/ui/status_pill.dart';
import '../config/household_strings.dart';
import '../model/household_models.dart';

class HouseholdInviteBanner extends StatelessWidget {
  const HouseholdInviteBanner({
    super.key,
    required this.invite,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
  });

  final PendingHouseholdInvite invite;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final isManager = invite.role == HouseholdRole.manager;
    final perms = isManager
        ? const [
            'View today\'s delivery status, tracking & delivery OTP',
            'Confirm delivery receipt at doorstep',
            'Book extra jar orders & skip today\'s plan',
            'Submit support complaints & ratings',
          ]
        : const [
            'View today\'s delivery status, live tracking & delivery OTP',
            'Confirm delivery receipt at doorstep',
            'Wallet, billing, plans & addresses remain Head-only',
          ];

    final accent = ShodashaTheme.blueAccentOf(context);
    return AppCard(
      borderColor: accent.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: Icon(
                  Icons.group_add_outlined,
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Household Invite',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    Text(
                      '${invite.headName} invited you',
                      style: TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                ),
              ),
              StatusPill(
                label: invite.role.displayLabel,
                tone: StatusPillTone.info,
                icon: Icons.verified_user_outlined,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (final line in perms)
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
                      line,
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
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: householdStrings['declineInvite']!,
                  kind: AppButtonKind.secondary,
                  onPressed: busy ? null : onDecline,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: AppButton(
                  label: householdStrings['acceptInvite']!,
                  kind: AppButtonKind.primary,
                  busy: busy,
                  busyLabel: 'Joining…',
                  onPressed: busy ? null : onAccept,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
