import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../views/other_views.dart';
import '../views/terminal_view.dart';
import 'bridge_help_screen.dart';
import 'settings_screen.dart';
import 'sidebar_order.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  PageController? _pages;
  String? _pagesWorkspace;

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  PageController _controllerFor(WorkspaceInfo ws, int index) {
    if (_pages == null || _pagesWorkspace != ws.id) {
      _pages?.dispose();
      _pages = PageController(initialPage: index);
      _pagesWorkspace = ws.id;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final p = _pages;
        if (p == null ||
            !p.hasClients ||
            _animating ||
            p.page?.round() == index) {
          return;
        }
        _animating = true;
        p
            .animateToPage(
              index,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            )
            .whenComplete(() => _animating = false);
      });
    }
    return _pages!;
  }

  bool _animating = false;

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    final ws = app.selectedWorkspace;
    final surfaces = ws?.surfaces ?? const <SurfaceInfo>[];
    final index = surfaces.indexWhere((s) => s.id == app.selectedSurfaceId);

    return Scaffold(
      key: _scaffold,
      drawer: const _Sidebar(),
      drawerEdgeDragWidth: 40,
      appBar: AppBar(
        titleSpacing: 0,
        leading: IconButton(
          icon: Badge(
            isLabelVisible:
                (app.state?.notifications.where((n) => !n.isRead).length ?? 0) >
                0,
            backgroundColor: t.attention,
            smallSize: 8,
            child: const Icon(Icons.menu),
          ),
          onPressed: () => _scaffold.currentState?.openDrawer(),
        ),
        title: Row(
          children: [
            if (ws?.customColor != null)
              Container(
                width: 4,
                height: 18,
                margin: const EdgeInsets.only(right: 8),
                color: ws!.customColor,
              ),
            Expanded(
              child: Text(
                ws?.title ?? 'Shannon',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (ws != null && app.selectedSurface != null)
            _TabMenu(workspace: ws, surface: app.selectedSurface!),
        ],
        bottom: ws == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(40),
                child: _TabStrip(workspace: ws),
              ),
      ),
      body: ws == null
          ? _EmptyState(error: app.error)
          : surfaces.isEmpty
          ? Center(
              child: Text(
                'No tabs in this workspace',
                style: TextStyle(color: t.muted),
              ),
            )
          : PageView.builder(
              controller: _controllerFor(ws, index < 0 ? 0 : index),
              itemCount: surfaces.length,
              onPageChanged: (i) {
                if (!_animating) app.selectSurface(surfaces[i].id);
              },
              itemBuilder: (context, i) {
                final s = surfaces[i];
                final active = s.id == app.selectedSurfaceId;
                if (s.isTerminal) {
                  return TerminalTab(
                    key: ValueKey('t-${s.id}'),
                    surface: s,
                    workspaceId: ws.id,
                    active: active,
                  );
                }
                if (s.isMarkdown) {
                  return MarkdownTab(
                    key: ValueKey('m-${s.id}'),
                    surface: s,
                    active: active,
                  );
                }
                if (s.isBrowser) {
                  return BrowserTab(
                    key: ValueKey('b-${s.id}'),
                    surface: s,
                    active: active,
                  );
                }
                return SnapshotTab(
                  key: ValueKey('s-${s.id}'),
                  surface: s,
                  active: active,
                );
              },
            ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({this.error});
  final String? error;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error == null)
              CircularProgressIndicator(color: t.accent)
            else
              Icon(Icons.cloud_off, size: 40, color: t.muted),
            const SizedBox(height: 16),
            Text(
              error ?? 'Connecting to cmux…',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted),
            ),
            if (error != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => AppStateScope.read(context).refresh(),
                child: const Text('Retry'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                ),
                child: const Text('Connection settings'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const BridgeHelpScreen(),
                  ),
                ),
                child: const Text('Troubleshoot'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Tab strip: every surface of the workspace, flat, horizontally scrollable.
// -----------------------------------------------------------------------------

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

class _TabStrip extends StatefulWidget {
  const _TabStrip({required this.workspace});
  final WorkspaceInfo workspace;

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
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

class _TabMenu extends StatelessWidget {
  const _TabMenu({required this.workspace, required this.surface});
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

Future<String?> promptText(
  BuildContext context,
  String title, {
  String initial = '',
  String? hint,
}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctl.text.trim()),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  return r ?? false;
}

// -----------------------------------------------------------------------------
// Sidebar: cmux-style workspace cards
// -----------------------------------------------------------------------------

class _Sidebar extends StatefulWidget {
  const _Sidebar();

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  bool _busy = false;

  // Long-press, like a phone's home screen: hold a row and it lifts; move to
  // drag it, or let go without moving for its menu.
  Offset? _downAt;
  double _moved = 0;

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    return Drawer(
      width: MediaQuery.of(context).size.width * 0.86,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
              child: Row(
                children: [
                  Image.asset('assets/images/mark.png', width: 24, height: 24),
                  const SizedBox(width: 8),
                  Text(
                    'Shannon',
                    style: TextStyle(
                      fontFamily: kMonoFont,
                      fontFamilyFallback: kMonoFallback,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: t.accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      app.connection.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.muted),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.settings_outlined, size: 20),
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('New workspace'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: t.fg,
                        side: BorderSide(color: t.divider),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => _newWorkspace(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.fg,
                      side: BorderSide(color: t.divider),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _newGroup(context),
                    child: const Tooltip(
                      message: 'New group',
                      child: Icon(Icons.create_new_folder_outlined, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (_busy) LinearProgressIndicator(minHeight: 2, color: t.accent),
            Expanded(
              child: app.state != null
                  ? RefreshIndicator(onRefresh: app.refresh, child: _list(app))
                  : const SizedBox(),
            ),
          ],
        ),
      ),
    );
  }

  /// Workspaces in sidebar order. Like cmux, a group shows as a folder header
  /// (its anchor workspace) with its members indented under it.
  ///
  /// Hold a row to drag it: drop a workspace under a group's header or
  /// between its members to put it in the group, outside to take it out;
  /// a header moves the whole group. Let go without moving for the menu.
  Widget _list(AppState app) {
    final s = app.state!;
    final rows = sidebarRows(s, app.groupCollapsed);
    return Listener(
      onPointerDown: (e) {
        _downAt = e.position;
        _moved = 0;
      },
      onPointerMove: (e) {
        final d = _downAt == null ? 0.0 : (e.position - _downAt!).distance;
        if (d > _moved) _moved = d;
      },
      child: ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
        physics: const AlwaysScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: rows.length,
        onReorderStart: (_) => HapticFeedback.mediumImpact(),
        onReorderEnd: (i) {
          if (_moved > 10 || i >= rows.length) return;
          final r = rows[i];
          if (r.isHeader) {
            _groupActions(context, r.header!);
          } else {
            final ws = s.workspace(r.workspace);
            if (ws != null) _WorkspaceCard.workspaceActions(context, ws);
          }
        },
        // [to] is already the index in the list without the dragged row.
        onReorderItem: (from, to) async {
          if (_busy || to == from || _moved <= 10) return;
          final want = dropResult(s, app.groupCollapsed, from, to);
          final messenger = ScaffoldMessenger.of(context);
          setState(() => _busy = true);
          try {
            await applyOrder(app, want);
          } catch (e) {
            messenger.showSnackBar(SnackBar(content: Text('$e')));
            await app.refresh(force: true);
          } finally {
            if (mounted) setState(() => _busy = false);
          }
        },
        itemBuilder: (context, i) {
          final r = rows[i];
          final Widget body;
          final String key;
          if (r.isHeader) {
            body = _GroupHeader(group: r.header!);
            key = 'g:${r.header!.id}';
          } else {
            body = Padding(
              padding: EdgeInsets.only(left: r.group != null ? 16 : 0),
              child: _WorkspaceCard(ws: s.workspace(r.workspace)!),
            );
            key = 'w:${r.workspace}';
          }
          return ReorderableDelayedDragStartListener(
            key: ValueKey(key),
            index: i,
            child: body,
          );
        },
      ),
    );
  }

  /// An empty group (cmux gives it its own workspace), in the folder of the
  /// workspace you're looking at.
  Future<void> _newGroup(BuildContext context) async {
    final app = AppStateScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final name = await promptText(context, 'New group');
    if (name == null || name.isEmpty) return;
    try {
      await app.client.createGroup(name, cwd: app.selectedWorkspace?.cwd);
      await app.refresh(force: true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  /// Like cmux's + button: no questions. The new workspace starts in the
  /// folder of the one you're looking at (cmux's "inherit working
  /// directory") and takes its name from the terminal.
  Future<void> _newWorkspace(BuildContext context) async {
    final app = AppStateScope.read(context);
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final current = app.selectedWorkspace;
      final r = await app.client.createWorkspace(
        cwd: current?.cwd,
        after: current?.id,
        groupId: current?.groupId,
      );
      final id = (r is Map) ? (r['workspace_id'] ?? r['id']) as String? : null;
      // The new workspace can take a moment to show up in the list.
      for (var i = 0; i < 10; i++) {
        await app.refresh(force: true);
        if (id == null || app.state?.workspace(id) != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (id != null) app.selectWorkspace(id);
      if (nav.mounted) nav.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

/// Picks a group for [ws], or makes a new one around it.
Future<void> _moveToGroup(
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

/// Long-press on a group header: rename it or dissolve it.
Future<void> _groupActions(BuildContext from, WorkspaceGroup g) async {
  final context = Navigator.of(from).context;
  final app = AppStateScope.read(context);
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(title: Text(g.name)),
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Rename group'),
            onTap: () => Navigator.pop(c, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_off_outlined),
            title: const Text('Ungroup'),
            subtitle: const Text('Its workspaces stay open'),
            onTap: () => Navigator.pop(c, 'ungroup'),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  try {
    if (action == 'rename') {
      final name = await promptText(context, 'Rename group', initial: g.name);
      if (name != null && name.isNotEmpty) {
        await app.client.renameGroup(g.id, name);
      }
    } else if (action == 'ungroup') {
      await app.client.ungroup(g.id);
    }
    await app.refresh();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

/// "⌄ 📁 Group 1": tap to open the group's own workspace, chevron to fold.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});
  final WorkspaceGroup group;

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    final selected =
        group.anchorId != null && group.anchorId == app.selectedWorkspaceId;
    final collapsed = app.groupCollapsed(group);
    // Like cmux: a selected group header gets a quiet grey fill, not the
    // workspace highlight color.
    final color = t.fg;
    final unread = group.anchorId == null
        ? 0
        : app.state?.notifications
                  .where((n) => !n.isRead && n.workspaceId == group.anchorId)
                  .length ??
              0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: selected ? t.surfaceHigh : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: group.anchorId == null
              ? () => app.toggleGroup(group)
              : () {
                  HapticFeedback.selectionClick();
                  app.selectWorkspace(group.anchorId!);
                  Navigator.pop(context);
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 10, 6),
            child: Row(
              children: [
                InkResponse(
                  radius: 18,
                  onTap: () => app.toggleGroup(group),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      collapsed ? Icons.chevron_right : Icons.expand_more,
                      size: 18,
                      color: t.muted,
                    ),
                  ),
                ),
                Icon(Icons.folder, size: 16, color: t.muted),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: color,
                    ),
                  ),
                ),
                // The header stands for the group's own workspace, so its
                // unread count goes here, after the name as in cmux.
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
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
                ],
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceCard extends StatelessWidget {
  const _WorkspaceCard({required this.ws});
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
                        Row(
                          children: [
                            if (ws.isPinned)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(
                                  Icons.push_pin,
                                  size: 12,
                                  color: mutedColor,
                                ),
                              ),
                            // Like cmux: the unread count leads the title.
                            if (unread > 0) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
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
                        ),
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
          await _moveToGroup(context, app, ws);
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

/// Claude's mark, drawn rather than typed: the ✻ glyph comes from a fallback
/// font that sits it off-center beside text.
class ClaudeMark extends StatelessWidget {
  const ClaudeMark({super.key, this.size = 14});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _ClaudeMarkPainter());
}

class _ClaudeMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final p = Paint()
      ..color = kClaudeOrange
      ..strokeWidth = size.shortestSide * 0.13
      ..strokeCap = StrokeCap.round;
    const rays = 8;
    for (var i = 0; i < rays; i++) {
      final a = i * pi / (rays / 2);
      final d = Offset(cos(a), sin(a));
      canvas.drawLine(c + d * (r * 0.32), c + d * (r * 0.92), p);
    }
  }

  @override
  bool shouldRepaint(_ClaudeMarkPainter old) => false;
}
