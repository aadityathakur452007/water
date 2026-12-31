import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Section title with an optional trailing action on the strict 8pt grid.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.topPadding,
    this.padding = const EdgeInsets.only(top: AppGrid.x3, bottom: AppGrid.x1),
  });

  final String title;
  final Widget? trailing;
  final double? topPadding;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final effectivePadding = topPadding != null
        ? EdgeInsets.only(top: topPadding!, bottom: AppGrid.x1)
        : padding;
    return Padding(
      padding: effectivePadding,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: ShodashaType.titleOf(context)),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
