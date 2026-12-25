import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../../shared/ui/app_card.dart';

class CapabilityLockedBanner extends StatelessWidget {
  const CapabilityLockedBanner({
    super.key,
    required this.title,
    required this.message,
    this.roleLabel,
  });

  final String title;
  final String message;
  final String? roleLabel;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      elevation: false,
      color: ShodashaTheme.blueTint,
      borderColor: ShodashaTheme.blue.withValues(alpha: 0.28),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.lock_outline_rounded,
            size: 20,
            color: ShodashaTheme.link,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  roleLabel == null ? title : '$title · $roleLabel',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: ShodashaTheme.inkSecondary,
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
