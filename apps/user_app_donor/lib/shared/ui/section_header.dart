import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Section title with an optional trailing action and consistent 28dp/12dp rhythm.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.only(
      top: 28,
      bottom: 12,
    ),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: ShodashaTheme.ink,
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
