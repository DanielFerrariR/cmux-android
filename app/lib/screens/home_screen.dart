import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../views/other_views.dart';
import '../views/terminal_view.dart';
import 'bridge_help_screen.dart';
import 'settings_screen.dart';
import 'sidebar.dart';
import 'tab_strip.dart';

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
      drawer: const Sidebar(),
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
            TabMenu(workspace: ws, surface: app.selectedSurface!),
        ],
        bottom: ws == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(40),
                child: TabStrip(workspace: ws),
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
