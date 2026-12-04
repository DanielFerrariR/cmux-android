import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/bridge_client.dart';
import 'api/connection.dart';
import 'models/models.dart';
import 'theme.dart';

/// App-wide state: the bridge connection, the latest cmux snapshot and what the
/// phone is currently looking at. Polls `/state` while the app is in the
/// foreground and listens to `/events` for instant badge/theme updates.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState({required this.connection, required this.theme})
    : client = BridgeClient(connection) {
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  final BridgeConnection connection;
  final BridgeClient client;
  final ThemeController theme;

  CmuxState? state;
  String? error;
  bool get connected => state != null && error == null;

  String? selectedWorkspaceId;
  String? selectedSurfaceId;

  /// Last conversation fetched per terminal, so reopening a Claude tab shows
  /// it at once instead of the raw terminal first.
  final Map<
    String,
    ({bool available, List<TranscriptMessage> messages, String? version})
  >
  transcripts = {};

  /// Groups collapsed or expanded on the phone (starts as on the Mac).
  final Map<String, bool> _groupCollapsed = {};
  bool groupCollapsed(WorkspaceGroup g) => _groupCollapsed[g.id] ?? g.collapsed;
  void toggleGroup(WorkspaceGroup g) {
    _groupCollapsed[g.id] = !groupCollapsed(g);
    notifyListeners();
  }

  /// Tabs where the user chose the raw terminal over the chat view.
  final Set<String> _terminalMode = {};
  bool terminalMode(String surfaceId) => _terminalMode.contains(surfaceId);
  void setTerminalMode(String surfaceId, bool v) {
    v ? _terminalMode.add(surfaceId) : _terminalMode.remove(surfaceId);
    notifyListeners();
  }

  /// Tabs the user asked to resize on the Mac to the phone's size (for vim,
  /// htop, menus). Off by default: the phone adapts on its own.
  final Set<String> _resizeToPhone = {};
  bool resizeToPhone(String surfaceId) => _resizeToPhone.contains(surfaceId);
  void setResizeToPhone(String surfaceId, bool v) {
    v ? _resizeToPhone.add(surfaceId) : _resizeToPhone.remove(surfaceId);
    notifyListeners();
  }

  /// Stable device id prefix for terminal viewport client ids.
  final String deviceTag = List.generate(
    8,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join();

  Timer? _poll;
  StreamSubscription<BridgeEvent>? _events;
  bool _foreground = true;
  bool _refreshing = false;
  int _eventsBackoff = 1;

  Future<void> _start() async {
    // Reopen what the phone was showing last (not whatever the Mac has focused).
    final prefs = await SharedPreferences.getInstance();
    selectedWorkspaceId ??= prefs.getString('sel_workspace');
    selectedSurfaceId ??= prefs.getString('sel_surface');
    refresh();
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_foreground) refresh();
    });
    _listenEvents();
  }

  void _listenEvents() {
    _events?.cancel();
    _events = bridgeEvents(connection).listen(
      (e) {
        _eventsBackoff = 1;
        switch (e.event) {
          case 'hello':
          case 'theme':
            theme.updateFromJson(e.data['theme']);
            break;
          case 'notification':
          case 'notification_state':
            refresh();
            break;
        }
      },
      onError: (_) => _scheduleEventsReconnect(),
      onDone: _scheduleEventsReconnect,
      cancelOnError: true,
    );
  }

  void _scheduleEventsReconnect() {
    if (!_foreground) return;
    final delay = Duration(seconds: min(30, _eventsBackoff));
    _eventsBackoff = min(30, _eventsBackoff * 2);
    Future.delayed(delay, () {
      if (_foreground) _listenEvents();
    });
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final s = await client.state();
      state = s;
      error = null;
      if (s.theme != null) theme.update(s.theme!);
      theme.setAppearance(s.appearance);
      _ensureSelection();
      notifyListeners();
    } catch (e) {
      error = e.toString();
      notifyListeners();
    } finally {
      _refreshing = false;
    }
  }

  void _ensureSelection() {
    final s = state;
    if (s == null || s.workspaces.isEmpty) return;
    var ws = s.workspace(selectedWorkspaceId);
    if (ws == null) {
      ws = s.workspaces.firstWhere(
        (w) => w.isSelectedOnMac,
        orElse: () => s.workspaces.first,
      );
      selectedWorkspaceId = ws.id;
      selectedSurfaceId = null;
    }
    if (ws.surfaces.isEmpty) {
      selectedSurfaceId = null;
      return;
    }
    if (selectedSurfaceId == null ||
        !ws.surfaces.any((x) => x.id == selectedSurfaceId)) {
      selectedSurfaceId = ws.surfaces
          .firstWhere((x) => x.isFocused, orElse: () => ws!.surfaces.first)
          .id;
    }
  }

  WorkspaceInfo? get selectedWorkspace => state?.workspace(selectedWorkspaceId);

  SurfaceInfo? get selectedSurface {
    final ws = selectedWorkspace;
    if (ws == null) return null;
    for (final s in ws.surfaces) {
      if (s.id == selectedSurfaceId) return s;
    }
    return null;
  }

  void selectWorkspace(String id) {
    if (selectedWorkspaceId == id) return;
    selectedWorkspaceId = id;
    selectedSurfaceId = null;
    _ensureSelection();
    notifyListeners();
  }

  void selectSurface(String id) {
    if (selectedSurfaceId == id) return;
    selectedSurfaceId = id;
    notifyListeners();
    final ws = selectedWorkspaceId;
    if (ws != null && (state?.unreadForSurface(id) ?? 0) > 0) {
      client.markSurfaceRead(ws, id).then((_) => refresh());
    }
  }

  /// Opens the workspace/tab a notification points at.
  void openTarget({String? workspaceId, String? surfaceId}) {
    if (workspaceId != null) {
      selectedWorkspaceId = workspaceId;
      selectedSurfaceId = surfaceId;
    } else if (surfaceId != null && state != null) {
      for (final w in state!.workspaces) {
        if (w.surfaces.any((s) => s.id == surfaceId)) {
          selectedWorkspaceId = w.id;
          selectedSurfaceId = surfaceId;
        }
      }
    }
    _ensureSelection();
    notifyListeners();
    if (workspaceId != null && surfaceId != null) {
      client.markSurfaceRead(workspaceId, surfaceId).then((_) => refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    if (fg) {
      refresh();
      _listenEvents();
    } else {
      _events?.cancel();
    }
    notifyListeners();
  }

  bool get isForeground => _foreground;

  String? _savedWs, _savedSurface;

  @override
  void notifyListeners() {
    super.notifyListeners();
    if (_savedWs != selectedWorkspaceId || _savedSurface != selectedSurfaceId) {
      _savedWs = selectedWorkspaceId;
      _savedSurface = selectedSurfaceId;
      SharedPreferences.getInstance().then((p) {
        if (_savedWs != null) p.setString('sel_workspace', _savedWs!);
        if (_savedSurface != null) p.setString('sel_surface', _savedSurface!);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _events?.cancel();
    client.close();
    super.dispose();
  }
}

class AppStateScope extends InheritedNotifier<AppState> {
  const AppStateScope({
    super.key,
    required AppState state,
    required super.child,
  }) : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppStateScope>()!.notifier!;

  static AppState read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AppStateScope>()!.widget
              as AppStateScope)
          .notifier!;
}
