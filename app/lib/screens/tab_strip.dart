import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../widgets/claude_mark.dart';
import '../widgets/dialogs.dart';

/// cmux status icons are SF Symbol names; these are the Material look-alikes.
IconData sfSymbolIcon(String? name) {
  final n = name ?? '';
  if (n.startsWith('bolt')) return Icons.bolt;
  if (n.startsWith('pause')) return Icons.pause_circle_filled;
  if (n.startsWith('hourglass')) return Icons.hourglass_bottom;
  if (n.startsWith('hand')) return Icons.front_hand;
  if (n.startsWith('checkmark')) return Icons.check_circle;
  if (n.startsWith('exclamationmark') || n.startsWith('xmark')) {
    return Icons.error;
  }
  if (n.startsWith('bell')) return Icons.notifications;
  if (n.startsWith('questionmark')) return Icons.help;
  if (n.startsWith('play')) return Icons.play_circle_filled;
  if (n.startsWith('stop')) return Icons.stop_circle;
  return Icons.circle;
}

IconData surfaceIcon(String kind) {
  switch (kind) {
    case 'terminal':
      return Icons.terminal;
    case 'browser':
      return Icons.public;
    case 'markdown':
      return Icons.article_outlined;
    case 'diff':
      return Icons.difference_outlined;
    case 'simulator':
      return Icons.phone_iphone;
    default:
      return Icons.insert_drive_file_outlined;
  }
}

class TabStrip extends StatefulWidget {
  const TabStrip({super.key, required this.workspace});
  final WorkspaceInfo workspace;

  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip> {
  final _keys = <String, GlobalKey>{};
  String? _lastSelected;

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    final ws = widget.workspace;
    final selected = app.selectedSurfaceId;
    if (selected != _lastSelected) {
      _lastSelected = selected;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _keys[selected]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 200),
            alignment: 0.5,
          );
        }
      });
    }
    return Container(
      height: 40,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.divider)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        children: [
          for (final s in ws.surfaces)
            _chip(context, app, t, ws, s, s.id == selected),
          IconButton(
            icon: Icon(Icons.add, size: 20, color: t.muted),
            tooltip: 'New terminal tab',
            onPressed: () async {
              try {
                await app.client.newTerminal(ws.id);
                await app.refresh();
                final last = app.selectedWorkspace?.surfaces.lastOrNull;
                if (last != null) app.selectSurface(last.id);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('$e')));
                }
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    AppState app,
    ThemeController t,
    WorkspaceInfo ws,
    SurfaceInfo s,
    bool selected,
  ) {
    final key = _keys.putIfAbsent(s.id, GlobalKey.new);
    final agent = ws.agentFor(s.id);
    final unread = (app.state?.unreadForSurface(s.id) ?? 0) > 0;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => app.selectSurface(s.id),
        onLongPress: () => showTabActions(context, ws, s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? t.surfaceHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? t.divider : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Like cmux: a Claude tab shows Claude's mark instead of the
              // terminal icon.
              if (agent?.agentSource?.toLowerCase().contains('claude') ?? false)
                const ClaudeMark(size: 14)
              else
                Icon(
                  surfaceIcon(s.kind),
                  size: 14,
                  color: selected ? t.fg : t.muted,
                ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected ? t.fg : t.muted,
                    fontWeight: selected ? FontWeight.w600 : null,
                  ),
                ),
              ),
              // On the Mac, a pane with unread notifications gets a ring, and
              // the panes sit side by side. The phone shows one tab at a time,
              // so the tab also carries a dot until it is read, in cmux's
              // accent like the Mac's tab bar (Pane Flash doesn't apply).
              if (unread) ...[
                const SizedBox(width: 6),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: t.cmuxAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showTabActions(
  BuildContext from,
  WorkspaceInfo ws,
  SurfaceInfo s,
) async {
  // The tab chip that opened this can be rebuilt by the next refresh while
  // the menu is open, which would end the flow silently. The navigator stays.
  final context = Navigator.of(from).context;
  final app = AppStateScope.read(context);
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(s.kind),
          ),
          // Not for a tab showing Claude's conversation: that is laid out
          // for the phone already.
          if (s.isTerminal &&
              (!app.agentConversations ||
                  app.transcripts[s.id]?.available != true))
            SwitchListTile(
              secondary: const Icon(Icons.fit_screen),
              value: app.fitToPhone(s.id),
              title: const Text('Fit to phone'),
              subtitle: const Text(
                'Size the Mac terminal to the phone while you view it here, '
                'so programs lay out for the phone. It gets its size back '
                'when you leave.',
              ),
              onChanged: (v) {
                app.setFitToPhone(s.id, v);
                Navigator.pop(c);
              },
            ),
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Rename tab'),
            onTap: () => Navigator.pop(c, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.close),
            title: const Text('Close tab'),
            onTap: () => Navigator.pop(c, 'close'),
          ),
          const Divider(height: 8),
          ListTile(
            leading: const Icon(Icons.public),
            title: const Text('New browser tab'),
            onTap: () => Navigator.pop(c, 'browser'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  try {
    if (action == 'rename') {
      final name = await promptText(context, 'Rename tab', initial: s.title);
      if (name != null && name.isNotEmpty) {
        await app.client.renameSurface(s.id, name);
      }
    } else if (action == 'browser') {
      final v = await promptText(
        context,
        'New browser tab',
        hint: 'URL, e.g. localhost:3000',
      );
      if (v == null || v.isEmpty) return;
      final url = v.contains('://')
          ? v
          : RegExp(r'^(localhost|127\.0\.0\.1)(:|/|$)').hasMatch(v)
          ? 'http://$v'
          : 'https://$v';
      final id = await app.client.newBrowser(ws.id, url);
      // Show it once the next state has it.
      for (var i = 0; i < 10 && id != null; i++) {
        await app.refresh(force: true);
        if (app.selectedWorkspace?.surfaces.any((x) => x.id == id) ?? false) {
          app.selectSurface(id);
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return;
    } else if (action == 'close') {
      final ok = await confirm(
        context,
        'Close "${s.title}"?',
        'This closes the tab on the Mac too, ending anything running in it.',
      );
      if (ok) await app.client.closeSurface(s.id);
    }
    await app.refresh();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

class TabMenu extends StatelessWidget {
  const TabMenu({super.key, required this.workspace, required this.surface});
  final WorkspaceInfo workspace;
  final SurfaceInfo surface;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.more_vert),
      onPressed: () => showTabActions(context, workspace, surface),
    );
  }
}
