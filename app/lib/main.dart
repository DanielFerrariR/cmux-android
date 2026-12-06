import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/connection.dart';
import 'app_state.dart';
import 'screens/connect_screen.dart';
import 'screens/home_screen.dart';
import 'services/notify_service.dart';
import 'theme.dart';
import 'widgets/legacy_material_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final theme = ThemeController();
  await theme.loadCached();
  final conn = await BridgeConnection.load();
  runApp(CmuxApp(theme: theme, initialConnection: conn));
}

class CmuxApp extends StatefulWidget {
  const CmuxApp({super.key, required this.theme, this.initialConnection});

  final ThemeController theme;
  final BridgeConnection? initialConnection;

  static CmuxAppState of(BuildContext context) =>
      context.findAncestorStateOfType<CmuxAppState>()!;

  @override
  State<CmuxApp> createState() => CmuxAppState();
}

class CmuxAppState extends State<CmuxApp> {
  AppState? _app;
  Map<String, dynamic>? _pendingTarget;
  final _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    if (widget.initialConnection != null) _attach(widget.initialConnection!);
    NotifyService.initUi(onOpen: _openTarget);
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeStartNotifications(),
    );
  }

  @override
  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    _app?.dispose();
    super.dispose();
  }

  void _onTaskData(Object data) => _app?.refresh();

  Future<void> _maybeStartNotifications() async {
    if (_app == null) return;
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('notifications_enabled');
    if (enabled == false) return;
    // First run: turn notifications on by default (asks for permission once).
    if (enabled == null) await prefs.setBool('notifications_enabled', true);
    if (await NotifyService.requestPermissions()) await NotifyService.start();
  }

  void _openTarget(Map<String, dynamic> target) {
    final app = _app;
    if (app == null) {
      _pendingTarget = target;
      return;
    }
    _navKey.currentState?.popUntil((r) => r.isFirst);
    app.openTarget(
      workspaceId: target['workspace_id'] as String?,
      surfaceId: target['surface_id'] as String?,
    );
  }

  void _attach(BridgeConnection conn) {
    _app?.dispose();
    _app = AppState(connection: conn, theme: widget.theme);
    conn.save(); // keep the service copy in sync
    final pending = _pendingTarget;
    if (pending != null) {
      _pendingTarget = null;
      Future.delayed(
        const Duration(milliseconds: 800),
        () => _openTarget(pending),
      );
    }
  }

  Future<void> forget() async {
    await BridgeConnection.clear();
    setState(() {
      _app?.dispose();
      _app = null;
    });
    _navKey.currentState?.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return CmuxTheme(
      controller: widget.theme,
      child: ListenableBuilder(
        listenable: widget.theme,
        builder: (context, _) {
          final app = _app;
          return MaterialApp(
            navigatorKey: _navKey,
            title: 'Shannon',
            debugShowCheckedModeBanner: false,
            theme: widget.theme.themeData,
            builder: (context, child) => LegacyMaterialBridge(
              child: app == null
                  ? child!
                  : AppStateScope(state: app, child: child!),
            ),
            home: app == null
                ? ConnectScreen(
                    initial: widget.initialConnection,
                    onConnected: (c) {
                      setState(() => _attach(c));
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _maybeStartNotifications(),
                      );
                    },
                  )
                : const HomeScreen(),
          );
        },
      ),
    );
  }
}
