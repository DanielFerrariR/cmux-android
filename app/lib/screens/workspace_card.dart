import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import 'tab_strip.dart';

/// Picks a group for [ws], or makes a new one around it.
Future<void> moveToGroup(
  BuildContext context,
  AppState app,
  WorkspaceInfo ws,
) async {
  final groups = [
    for (final g in app.state?.groups ?? const <WorkspaceGroup>[])
      if (g.id != ws.groupId) g,
  ];
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(title: Text('Move "${ws.title}" to')),
          for (final g in groups)
            ListTile(
              leading: const Icon(Icons.folder),
              title: Text(g.name),
              onTap: () => Navigator.pop(c, g.id),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('New group…'),
            onTap: () => Navigator.pop(c, ''),
          ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice.isNotEmpty) {
    await app.client.addToGroup(choice, ws.id);
    return;
  }
  final name = await promptText(context, 'New group');
  if (name == null || name.isEmpty) return;
  await app.client.createGroup(name, workspaceIds: [ws.id]);
}

class WorkspaceCard extends StatelessWidget {
  const WorkspaceCard({super.key, required this.ws});
  final WorkspaceInfo ws;

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    final selected = ws.id == app.selectedWorkspaceId;
    final unread =
        app.state?.notifications
            .where((n) => !n.isRead && n.workspaceId == ws.id)
            .length ??
        ws.unreadCount;
    // Like cmux: the selected workspace is filled with the theme color.
    final onFill = selected ? t.onHighlight : null;
    final titleColor = onFill ?? t.fg;
    final mutedColor = onFill?.withValues(alpha: 0.72) ?? t.muted;
    final status = ws.agentStatus;
    final branch = ws.gitBranches.isNotEmpty ? ws.gitBranches.first : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        // Like cmux, only the selected workspace is filled.
        color: selected ? t.highlight : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            app.selectWorkspace(ws.id);
            Navigator.pop(context);
          },
          // No ring, like cmux: the status line shows what needs you, and
          // only the selected workspace gets a fill.
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 4,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: ws.customColor ?? Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _titleRow(t, unread, titleColor, mutedColor),
                        if (ws.description != null)
                          _line(t, ws.description!, mutedColor),
                        // Like cmux: the latest notification first, then one
                        // line per status entry, then the
                        // branch, then the folder.
                        if (unread > 0 && ws.latestNotification != null)
                          _line(t, ws.latestNotification!, onFill ?? t.fg),
                        if (ws.statusEntries.isNotEmpty)
                          for (final e in ws.statusEntries)
                            _status(
                              sfSymbolIcon(e.icon),
                              e.value,
                              onFill != null
                                  ? titleColor
                                  : (e.color ?? mutedColor),
                              onFill ?? mutedColor,
                            )
                        else if (status != null)
                          _status(
                            ws.anyNeedsInput ? Icons.front_hand : Icons.bolt,
                            status,
                            onFill ??
                                (ws.anyNeedsInput ? t.warning : t.attention),
                            onFill ?? mutedColor,
                          ),
                        if (branch != null || ws.pullRequests.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                if (branch != null)
                                  _meta(
                                    t,
                                    mutedColor,
                                    null,
                                    '${branch.branch}${branch.dirty ? '*' : ''}',
                                  ),
                                if (ws.pullRequests.isNotEmpty)
                                  _meta(
                                    t,
                                    mutedColor,
                                    null,
                                    'PR ${_prLabel(ws.pullRequests.first)}',
                                  ),
                              ],
                            ),
                          ),
                        if (ws.cwd != null)
                          _line(
                            t,
                            ws.cwd!.replaceFirst(RegExp(r'^/Users/[^/]+'), '~'),
                            mutedColor,
                            mono: true,
                          ),
                        // Every listening port, underlined, under the path
                        // as in cmux.
                        if (ws.ports.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                for (final p in ws.ports)
                                  Text(
                                    ':$p',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: mutedColor,
                                      fontFamily: kMonoFont,
                                      fontFamilyFallback: kMonoFallback,
                                      decoration: TextDecoration.underline,
                                      decorationColor: mutedColor,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Pin, unread count and title, as on cmux's cards.
  Widget _titleRow(
    ThemeController t,
    int unread,
    Color titleColor,
    Color mutedColor,
  ) {
    return Row(
      children: [
        if (ws.isPinned)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(Icons.push_pin, size: 12, color: mutedColor),
          ),
        // Like cmux: the unread count leads the title.
        if (unread > 0) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: t.attention,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              '$unread',
              style: TextStyle(
                fontSize: 11,
                color: t.onAttention,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            ws.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: titleColor,
            ),
          ),
        ),
      ],
    );
  }

  static String _prLabel(String url) {
    final m = RegExp(r'/pull/(\d+)').firstMatch(url);
    return m != null ? '#${m.group(1)}' : '';
  }

  Widget _line(
    ThemeController t,
    String text,
    Color color, {
    bool italic = false,
    bool mono = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text(
      text.replaceAll('\n', ' '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        color: color,
        fontStyle: italic ? FontStyle.italic : null,
        fontFamily: mono ? kMonoFont : null,
      ),
    ),
  );

  Widget _status(IconData icon, String text, Color iconColor, Color color) =>
      Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(
          children: [
            Icon(icon, size: 12, color: iconColor),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                text.replaceAll('\n', ' '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: color),
              ),
            ),
          ],
        ),
      );

  Widget _meta(ThemeController t, Color color, IconData? icon, String text) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 11.5,
              color: color,
              fontFamily: kMonoFont,
              fontFamilyFallback: kMonoFallback,
            ),
          ),
        ],
      );

  static Future<void> workspaceActions(
    BuildContext from,
    WorkspaceInfo ws,
  ) async {
    // Same as showTabActions: don't depend on the card staying mounted.
    final context = Navigator.of(from).context;
    final app = AppStateScope.read(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(ws.title)),
            ListTile(
              leading: const Icon(Icons.desktop_mac_outlined),
              title: const Text('Show on Mac'),
              onTap: () => Navigator.pop(c, 'select'),
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Move to group…'),
              onTap: () => Navigator.pop(c, 'move'),
            ),
            if (ws.groupId != null)
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('Remove from group'),
                onTap: () => Navigator.pop(c, 'ungroup'),
              ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Close workspace'),
              onTap: () => Navigator.pop(c, 'close'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    try {
      switch (action) {
        case 'select':
          await app.client.selectWorkspaceOnMac(ws.id);
          break;
        case 'rename':
          final name = await promptText(
            context,
            'Rename workspace',
            initial: ws.title,
          );
          if (name != null && name.isNotEmpty) {
            await app.client.renameWorkspace(ws.id, name);
          }
          break;
        case 'move':
          await moveToGroup(context, app, ws);
          break;
        case 'ungroup':
          await app.client.removeFromGroup(ws.id);
          break;
        case 'close':
          if (!context.mounted) return;
          final ok = await confirm(
            context,
            'Close "${ws.title}"?',
            'This closes the workspace and its tabs on the Mac too, ending anything running in them.',
          );
          if (ok) await app.client.closeWorkspace(ws.id);
          break;
      }
      await app.refresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}
