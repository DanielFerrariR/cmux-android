import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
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

  /// Whether agent tabs (Claude Code) show the conversation as a chat, from
  /// the session transcript. Off, they are plain terminals, which Fit to
  /// phone can size to the phone. Saved on the phone; on by default.
  bool agentConversations = true;
  void setAgentConversations(bool on) {
    agentConversations = on;
    notifyListeners();
    SharedPreferences.getInstance().then(
      (p) => p.setBool('agent_conversations', on),
    );
  }

  /// Terminal tabs the user fits to the phone: while one is on screen, the
  /// Mac terminal is sized to the phone. Off by default.
  final Set<String> _fitToPhone = {};
  bool fitToPhone(String surfaceId) => _fitToPhone.contains(surfaceId);
  void setFitToPhone(String surfaceId, bool on) {
    on ? _fitToPhone.add(surfaceId) : _fitToPhone.remove(surfaceId);
    notifyListeners();
  }

  /// Random per app run, for this phone's terminal viewer ids.
  final String deviceTag = List.generate(
    8,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join();

  /// Groups collapsed or expanded on the phone (starts as on the Mac).
  final Map<String, bool> _groupCollapsed = {};
  bool groupCollapsed(WorkspaceGroup g) => _groupCollapsed[g.id] ?? g.collapsed;
  void toggleGroup(WorkspaceGroup g) {
    _groupCollapsed[g.id] = !groupCollapsed(g);
    notifyListeners();
  }

  /// Surfaces to flash, like cmux's pane flash (a double blink).
  final _flashes = StreamController<String>.broadcast();
  Stream<String> get flashes => _flashes.stream;
  void flash(String surfaceId) => _flashes.add(surfaceId);

  /// Like cmux's paneFlashOnTyping: typing in a tab dismisses its
  /// notifications, with a flash. Just looking at it does not.
  void noteInput(String surfaceId) => dismissUnread(surfaceId, flash: true);

  /// Marks a tab's notifications read, as clicking a pane does in cmux.
  void dismissUnread(String surfaceId, {bool flash = false}) {
    final ws = selectedWorkspaceId;
    if (ws == null || (state?.unreadForSurface(surfaceId) ?? 0) == 0) return;
    if (flash) this.flash(surfaceId);
    client.clearSurfaceNotifications(ws, surfaceId).then((_) => refresh());
  }

  Timer? _poll;
  StreamSubscription<BridgeEvent>? _events;
  Timer? _eventsRetry;
  bool _disposed = false;
  bool _foreground = true;
  bool _refreshing = false;
  int _eventsBackoff = 1;

  Future<void> _start() async {
    // Reopen what the phone was showing last (not whatever the Mac has focused).
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    selectedWorkspaceId ??= prefs.getString('sel_workspace');
    selectedSurfaceId ??= prefs.getString('sel_surface');
    final conversations = prefs.getBool('agent_conversations') ?? true;
    if (conversations != agentConversations) {
      agentConversations = conversations;
      notifyListeners();
    }
    unawaited(refresh());
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_foreground) refresh();
    });
    _listenEvents();
  }

  void _listenEvents() {
    _eventsRetry?.cancel();
    _events?.cancel();
    if (_disposed) return;
    _events = bridgeEvents(connection).listen(
      (e) {
        _eventsBackoff = 1;
        switch (e.event) {
          case 'hello':
          case 'theme':
            theme.updateFromJson(e.data['theme']);
            break;
          case 'notification':
            // No flash for a new one, as in cmux: its ring just appears.
            // The flash comes when the tab's notifications are dismissed.
            refresh();
            break;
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
    if (!_foreground || _disposed) return;
    final delay = Duration(seconds: min(30, _eventsBackoff));
    _eventsBackoff = min(30, _eventsBackoff * 2);
    _eventsRetry?.cancel();
    // A Timer, so dispose() can cancel it: a forgotten Mac must not reconnect.
    _eventsRetry = Timer(delay, () {
      if (_foreground) _listenEvents();
    });
  }

  /// [force] waits for a refresh already under way and then runs another, so
  /// the caller sees state fetched after its own change.
  Future<void> refresh({bool force = false}) async {
    while (force && _refreshing) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_refreshing) return;
    _refreshing = true;
    try {
      final s = await client.state();
      if (_disposed) return;
      state = s;
      error = null;
      if (s.theme != null) theme.update(s.theme!);
      theme.setAppearance(s.appearance);
      _ensureSelection();
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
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
      client
          .clearSurfaceNotifications(workspaceId, surfaceId)
          .then((_) => refresh());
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
      _eventsRetry?.cancel();
      _events?.cancel();
    }
    notifyListeners();
  }

  bool get isForeground => _foreground;

  String? _savedWs, _savedSurface;
  String? _toldService = '';

  /// Tells the notification service which tab is on screen, so it doesn't
  /// also post an Android notification for it.
  void _tellServiceVisible() {
    final visible = _foreground ? selectedSurfaceId : null;
    if (visible == _toldService) return;
    _toldService = visible;
    FlutterForegroundTask.sendDataToTask({'visible_surface': visible});
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    _tellServiceVisible();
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
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _eventsRetry?.cancel();
    _events?.cancel();
    _flashes.close();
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
