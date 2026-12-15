import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import 'help_content.dart';

/// The help window: topics on the left, a filter box, the topic on the right.
Future<void> showHelp(BuildContext context, {String? topic}) => showDialog<void>(
  context: context,
  builder: (_) => _HelpDialog(initial: topic),
);

class _HelpDialog extends ConsumerStatefulWidget {
  const _HelpDialog({this.initial});
  final String? initial;

  @override
  ConsumerState<_HelpDialog> createState() => _HelpDialogState();
}

class _HelpDialogState extends ConsumerState<_HelpDialog> {
  late String _topic = widget.initial ?? HelpTopics.all.first.id;
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  List<HelpTopic> get _visible {
    final q = _filter.text.trim().toLowerCase();
    if (q.isEmpty) return HelpTopics.all;
    final words = q.split(RegExp(r'\s+'));
    return [
      for (final t in HelpTopics.all)
        if (words.every((w) => t.searchText.contains(w) || (t.id == HelpTopics.shortcutsId && _shortcutsMatch(w)))) t,
    ];
  }

  bool _shortcutsMatch(String word) =>
      ShortcutTable.groups.values.any((entries) => entries.any((e) => e.action.toLowerCase().contains(word)));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final visible = _visible;
    final current = visible.where((t) => t.id == _topic).firstOrNull ?? visible.firstOrNull;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 860,
        height: 600,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: c.sidebar,
              child: Container(
                width: 230,
                padding: const EdgeInsets.all(Insets.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                      child: Text('Papyr Help', style: context.text.titleMedium),
                    ),
                    TextField(
                      controller: _filter,
                      autofocus: true,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Search help',
                        prefixIcon: Icon(Icons.search, size: 18),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: Insets.sm),
                    Expanded(
                      child: ListView(
                        children: [
                          for (final t in visible)
                            ListTile(
                              dense: true,
                              selected: t.id == current?.id,
                              selectedTileColor: c.selected,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              leading: Icon(t.icon, size: 18),
                              title: Text(t.title),
                              onTap: () => setState(() => _topic = t.id),
                            ),
                          if (visible.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(Insets.md),
                              child: Text('Nothing matches.', style: context.text.bodySmall),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            VerticalDivider(width: 1, color: c.border),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ),
                  Expanded(
                    child: current == null
                        ? const SizedBox()
                        : SingleChildScrollView(
                            key: ValueKey(current.id),
                            padding: const EdgeInsets.fromLTRB(32, 0, 32, 32),
                            child: current.id == HelpTopics.shortcutsId
                                ? const ShortcutsView()
                                : _TopicView(topic: current),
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

class _TopicView extends StatelessWidget {
  const _TopicView({required this.topic});
  final HelpTopic topic;

  @override
  Widget build(BuildContext context) {
    final body = context.text.bodyMedium?.copyWith(height: 1.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(topic.title, style: context.text.headlineSmall),
        const SizedBox(height: Insets.md),
        for (final block in topic.blocks)
          switch (block) {
            HelpText(:final text, heading: true) => Padding(
              padding: const EdgeInsets.only(top: Insets.md, bottom: Insets.xs),
              child: Text(text, style: context.text.titleSmall),
            ),
            HelpText(:final text) => Padding(
              padding: const EdgeInsets.only(bottom: Insets.sm),
              child: Text(text, style: body),
            ),
            HelpList(:final items) => Padding(
              padding: const EdgeInsets.only(bottom: Insets.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1, right: 10),
                            child: Text('•', style: body),
                          ),
                          Expanded(child: Text(item, style: body)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          },
      ],
    );
  }
}

/// Every shortcut, with this platform's keys.
class ShortcutsView extends ConsumerWidget {
  const ShortcutsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(platformShortcutsProvider);
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Keyboard shortcuts', style: context.text.headlineSmall),
        for (final MapEntry(key: group, value: entries) in ShortcutTable.groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: Insets.lg, bottom: Insets.sm),
            child: Text(group, style: context.text.titleSmall),
          ),
          for (final e in entries)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(e.action, style: context.text.bodyMedium)),
                  const SizedBox(width: Insets.md),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: c.surfaceRaised,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: c.border),
                    ),
                    child: Text(e.keys(s), style: context.text.labelMedium),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
