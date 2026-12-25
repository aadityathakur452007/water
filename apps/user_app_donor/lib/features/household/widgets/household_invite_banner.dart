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

    return AppCard(
      borderColor: ShodashaTheme.blue.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTint,
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                ),
                child: const Icon(
                  Icons.group_add_outlined,
                  color: ShodashaTheme.blue,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Household Invite',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    Text(
                      '${invite.headName} invited you',
                      style: const TextStyle(
                        fontSize: 13,
                        color: ShodashaTheme.muted,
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
                  const Icon(
                    Icons.check_circle_outline,
                    size: 16,
                    color: ShodashaTheme.blue,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      line,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: ShodashaTheme.inkSecondary,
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
