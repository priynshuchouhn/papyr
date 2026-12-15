import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/models/library_models.dart';

/// Sentinel result meaning "no folder" (library root).
const rootFolderChoice = '';

/// Lets the user pick a destination folder. Returns a folder id,
/// [rootFolderChoice] for the root, or null when cancelled.
Future<String?> showMoveToDialog(BuildContext context, {required List<Folder> folders, String? currentFolderId}) {
  final byParent = <String?, List<Folder>>{};
  for (final f in folders) {
    byParent.putIfAbsent(f.parentId, () => []).add(f);
  }
  final rows = <(Folder, int)>[];
  void walk(String? parent, int depth) {
    for (final f in byParent[parent] ?? const <Folder>[]) {
      rows.add((f, depth));
      walk(f.id, depth + 1);
    }
  }

  walk(null, 0);
  return showDialog<String>(
    context: context,
    builder: (context) {
      final c = context.colors;
      Widget tile(String id, String name, IconData icon, int depth) {
        final current = (currentFolderId ?? rootFolderChoice) == id;
        return ListTile(
          dense: true,
          enabled: !current,
          contentPadding: EdgeInsets.only(left: 12.0 + depth * 18, right: 12),
          leading: Icon(icon, size: 18, color: current ? c.textTertiary : c.textSecondary),
          title: Text(name),
          trailing: current ? Text('Current', style: context.text.bodySmall) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
          onTap: () => Navigator.of(context).pop(id),
        );
      }

      return AlertDialog(
        title: const Text('Move to'),
        contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
        content: SizedBox(
          width: 340,
          height: 320,
          child: ListView(
            children: [
              tile(rootFolderChoice, 'Library (no folder)', Icons.inbox_outlined, 0),
              for (final (f, depth) in rows) tile(f.id, f.name, Icons.folder_outlined, depth),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
      );
    },
  );
}
