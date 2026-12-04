// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../views/other_views.dart';
import '../views/terminal_view.dart';
import 'settings_screen.dart';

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
                ws?.title ?? 'cmux',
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
          _ConnectionDot(ok: app.connected),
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

class _ConnectionDot extends StatelessWidget {
  const _ConnectionDot({required this.ok});
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final app = AppStateScope.of(context);
    return Tooltip(
      message: ok
          ? 'Connected to ${app.connection.label}'
          : (app.error ?? 'Connecting…'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Icon(Icons.circle, size: 9, color: ok ? t.success : t.danger),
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
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
                child: const Text('Connection settings'),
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
    final key = _keys.putIfAbsent(s.id, () => GlobalKey());
    final agent = ws.agentFor(s.id);
    final unread = app.state?.unreadForSurface(s.id) ?? 0;
    final focusedOnMac = s.isFocused && ws.isSelectedOnMac;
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
            // No attention ring, like cmux: the status icon and unread
            // badge on the tab say what needs you.
            border: Border.all(
              color: selected ? t.divider : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
              if (agent?.agentState != null) ...[
                const SizedBox(width: 6),
                _AgentDot(agent: agent!),
              ],
              if (focusedOnMac) ...[
                const SizedBox(width: 5),
                Tooltip(
                  message: 'Focused on the Mac',
                  child: Icon(
                    Icons.desktop_mac_outlined,
                    size: 12,
                    color: t.muted,
                  ),
                ),
              ],
              if (unread > 0) ...[
                const SizedBox(width: 5),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: t.attention,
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

class _AgentDot extends StatelessWidget {
  const _AgentDot({required this.agent});
  final TerminalAgentInfo agent;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final color = agent.needsInput
        ? t.warning
        : (agent.isRunning ? t.attention : t.muted);
    return Tooltip(
      message: '${agent.agentSource ?? 'agent'}: ${agent.agentState}',
      child: Icon(
        agent.needsInput
            ? Icons.front_hand
            : (agent.isRunning ? Icons.bolt : Icons.check_circle_outline),
        size: 13,
        color: color,
      ),
    );
  }
}

Future<void> showTabActions(
  BuildContext context,
  WorkspaceInfo ws,
  SurfaceInfo s,
) async {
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
          if (s.isTerminal) ...[
            SwitchListTile(
              value: !app.terminalMode(s.id),
              title: const Text('Chat view'),
              subtitle: const Text(
                'Show a Claude Code session as a conversation laid out for '
                'the phone. Off shows the terminal, re-wrapped.',
              ),
              onChanged: (v) {
                app.setTerminalMode(s.id, !v);
                Navigator.pop(c);
              },
            ),
            SwitchListTile(
              value: app.resizeToPhone(s.id),
              title: const Text('Resize Mac terminal to phone'),
              subtitle: const Text(
                'For vim, htop or menus. Narrows it on the Mac while you '
                'view it here.',
              ),
              onChanged: (v) {
                app.setResizeToPhone(s.id, v);
                if (v) app.setTerminalMode(s.id, true);
                Navigator.pop(c);
              },
            ),
          ],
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
    } else if (action == 'close') {
      final ok = await confirm(
        context,
        'Close "${s.title}"?',
        'This closes the tab on the Mac too.',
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

class _Sidebar extends StatelessWidget {
  const _Sidebar();

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    final workspaces = app.state?.workspaces ?? const <WorkspaceInfo>[];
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
                  Text(
                    'cmux',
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
                        MaterialPageRoute(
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
              child: SizedBox(
                width: double.infinity,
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
            ),
            const SizedBox(height: 6),
            Expanded(
              child: RefreshIndicator(
                onRefresh: app.refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                  children: _sidebarItems(app, workspaces),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Workspaces in sidebar order. Like cmux, a group shows as a folder header
  /// (its anchor workspace) with its members indented under it.
  List<Widget> _sidebarItems(AppState app, List<WorkspaceInfo> workspaces) {
    final items = <Widget>[];
    final shown = <String>{};
    for (final ws in workspaces) {
      final g = app.state?.group(ws.groupId);
      if (g == null) {
        items.add(_WorkspaceCard(ws: ws));
        continue;
      }
      if (!shown.add(g.id)) continue;
      items.add(_GroupHeader(group: g));
      if (app.groupCollapsed(g)) continue;
      for (final m in workspaces) {
        if (m.groupId != g.id || m.id == g.anchorId) continue;
        items.add(
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: _WorkspaceCard(ws: m),
          ),
        );
      }
    }
    return items;
  }

  Future<void> _newWorkspace(BuildContext context) async {
    final app = AppStateScope.read(context);
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _NewWorkspaceDialog(),
    );
    if (result == null) return;
    try {
      final r = await app.client.createWorkspace(
        name: result['name'],
        cwd: result['cwd'],
        command: result['command'],
      );
      await app.refresh();
      final id = (r is Map) ? (r['workspace_id'] ?? r['id']) as String? : null;
      if (id != null) app.selectWorkspace(id);
      if (context.mounted) Navigator.pop(context);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _NewWorkspaceDialog extends StatefulWidget {
  const _NewWorkspaceDialog();

  @override
  State<_NewWorkspaceDialog> createState() => _NewWorkspaceDialogState();
}

class _NewWorkspaceDialogState extends State<_NewWorkspaceDialog> {
  final _name = TextEditingController();
  final _cwd = TextEditingController();
  final _cmd = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New workspace'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _cwd,
              decoration: const InputDecoration(
                labelText: 'Directory (optional)',
                hintText: '~/Projects/app',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _cmd,
              style: const TextStyle(fontFamily: kMonoFont),
              decoration: const InputDecoration(
                labelText: 'Run command (optional)',
                hintText: 'claude',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, {
            'name': _name.text.trim(),
            'cwd': _cwd.text.trim(),
            'command': _cmd.text.trim(),
          }),
          child: const Text('Create'),
        ),
      ],
    );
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
    final color = selected ? t.onHighlight : t.fg;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: selected ? t.highlight : Colors.transparent,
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
                      color: selected ? color : t.muted,
                    ),
                  ),
                ),
                Icon(Icons.folder, size: 16, color: selected ? color : t.muted),
                const SizedBox(width: 8),
                Expanded(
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
    final preview = ws.latestNotification ?? ws.preview ?? ws.latestSubmitted;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        // Like cmux, only the selected workspace is filled; the one open on
        // the Mac just carries the small monitor icon.
        color: selected ? t.highlight : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            app.selectWorkspace(ws.id);
            Navigator.pop(context);
          },
          onLongPress: () => _workspaceActions(context, ws),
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
                            if (ws.isSelectedOnMac)
                              Tooltip(
                                message: 'Active on the Mac',
                                child: Icon(
                                  Icons.desktop_mac_outlined,
                                  size: 13,
                                  color: mutedColor,
                                ),
                              ),
                            if (unread > 0) ...[
                              const SizedBox(width: 6),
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
                          ],
                        ),
                        if (ws.description != null)
                          _line(t, ws.description!, mutedColor),
                        if (status != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Row(
                              children: [
                                Icon(
                                  ws.anyNeedsInput
                                      ? Icons.front_hand
                                      : Icons.bolt,
                                  size: 13,
                                  color:
                                      onFill ??
                                      (ws.anyNeedsInput
                                          ? t.warning
                                          : t.attention),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    status,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: onFill ?? t.fg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (branch != null ||
                            ws.ports.isNotEmpty ||
                            ws.pullRequests.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                if (branch != null)
                                  _meta(
                                    t,
                                    mutedColor,
                                    Icons.call_split,
                                    '${branch.branch}${branch.dirty ? '*' : ''}',
                                  ),
                                if (ws.pullRequests.isNotEmpty)
                                  _meta(
                                    t,
                                    mutedColor,
                                    Icons.merge_type,
                                    'PR ${_prLabel(ws.pullRequests.first)}',
                                  ),
                                if (ws.ports.isNotEmpty)
                                  _meta(
                                    t,
                                    mutedColor,
                                    Icons.lan_outlined,
                                    ws.ports
                                        .take(3)
                                        .map((p) => ':$p')
                                        .join(' '),
                                  ),
                              ],
                            ),
                          ),
                        if (preview != null)
                          _line(t, preview, mutedColor, italic: true),
                        if (ws.cwd != null && status == null && branch == null)
                          _line(
                            t,
                            ws.cwd!.replaceFirst(RegExp(r'^/Users/[^/]+'), '~'),
                            mutedColor,
                            mono: true,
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

  Widget _meta(ThemeController t, Color color, IconData icon, String text) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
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

  Future<void> _workspaceActions(BuildContext context, WorkspaceInfo ws) async {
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
        case 'close':
          if (!context.mounted) return;
          final ok = await confirm(
            context,
            'Close "${ws.title}"?',
            'This closes the workspace and its terminals on the Mac.',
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
