import 'package:flutter/material.dart';

/// One entry of a context menu. A null [onSelected] renders a divider.
class MenuEntry {
  const MenuEntry(this.label, {this.icon, this.onSelected, this.destructive = false, this.shortcut});
  const MenuEntry.divider() : label = '', icon = null, onSelected = null, destructive = false, shortcut = null;

  final String label;
  final IconData? icon;
  final VoidCallback? onSelected;
  final bool destructive;
  final String? shortcut;

  bool get isDivider => label.isEmpty;
}

List<Widget> buildMenuItems(BuildContext context, List<MenuEntry> entries) {
  final danger = Theme.of(context).colorScheme.error;
  return [
    for (final e in entries)
      if (e.isDivider)
        const Divider(height: 9)
      else
        MenuItemButton(
          leadingIcon: e.icon == null ? null : Icon(e.icon, size: 16, color: e.destructive ? danger : null),
          trailingIcon: e.shortcut == null ? null : Text(e.shortcut!, style: Theme.of(context).textTheme.bodySmall),
          onPressed: e.onSelected,
          child: Text(e.label, style: e.destructive ? TextStyle(color: danger) : null),
        ),
  ];
}

/// Opens a menu on right-click (or ctrl-click) at the pointer position.
class ContextMenuRegion extends StatefulWidget {
  const ContextMenuRegion({super.key, required this.entries, required this.child});

  final List<MenuEntry> Function() entries;
  final Widget child;

  @override
  State<ContextMenuRegion> createState() => _ContextMenuRegionState();
}

class _ContextMenuRegionState extends State<ContextMenuRegion> {
  final _controller = MenuController();
  List<MenuEntry> _entries = const [];

  void _open(Offset position) {
    setState(() => _entries = widget.entries());
    _controller.open(position: position);
  }

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      controller: _controller,
      menuChildren: buildMenuItems(context, _entries),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: (d) => _open(d.localPosition),
        // Touch screens: press and hold.
        onLongPressStart: (d) => _open(d.localPosition),
        child: widget.child,
      ),
    );
  }
}

/// A "⋯" button that opens the same kind of menu.
class MoreMenuButton extends StatelessWidget {
  const MoreMenuButton({super.key, required this.entries, this.icon = Icons.more_horiz, this.tooltip = 'More'});

  final List<MenuEntry> Function() entries;
  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: buildMenuItems(context, entries()),
      builder: (context, controller, _) => IconButton(
        tooltip: tooltip,
        icon: Icon(icon),
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
