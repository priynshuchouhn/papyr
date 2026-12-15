import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, size: 26, color: c.accent),
            ),
            const SizedBox(height: Insets.lg),
            Text(title, style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: Insets.xs + 2),
            Text(
              message,
              style: context.text.bodyMedium?.copyWith(color: c.textSecondary, height: 1.5),
              textAlign: TextAlign.center,
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: Insets.xl),
              Wrap(spacing: Insets.sm, runSpacing: Insets.sm, alignment: WrapAlignment.center, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}
