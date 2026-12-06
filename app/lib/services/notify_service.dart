import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show Color;

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../api/bridge_client.dart';
import '../api/connection.dart';

/// Keeps a connection to the bridge's `/events` stream from an Android
/// foreground service, so cmux notifications ("Claude finished", "Agent is
/// asking a question"...) reach the phone while the app is in the background.
/// No Google push is involved: everything stays on the tailnet.
class NotifyService {
  static final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();

  static const channelId = 'cmux_alerts';
  static const _serviceChannelId = 'cmux_connection';

  /// Called from the UI isolate at startup.
  static Future<void> initUi({
    required void Function(Map<String, dynamic> target) onOpen,
  }) async {
    FlutterForegroundTask.initCommunicationPort();
    await _initPlugin(onTap: onOpen);
    final launch = await plugin.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload;
    if ((launch?.didNotificationLaunchApp ?? false) && payload != null) {
      final target = _decode(payload);
      if (target != null) scheduleMicrotask(() => onOpen(target));
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: _serviceChannelId,
        channelName: 'Connection',
        channelDescription: 'Keeps Shannon connected to your Mac so agent notifications arrive.',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(60000),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  static Map<String, dynamic>? _decode(String payload) {
    try {
      return (jsonDecode(payload) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _initPlugin({
    void Function(Map<String, dynamic> target)? onTap,
  }) async {
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_shannon'),
      ),
      onDidReceiveNotificationResponse: (r) {
        final p = r.payload;
        if (p == null || onTap == null) return;
        final target = _decode(p);
        if (target != null) onTap(target);
      },
    );
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        'Agent notifications',
        description: 'Agent finished, needs input, etc.',
        importance: Importance.high,
      ),
    );
  }

  static Future<bool> requestPermissions() async {
    final perm = await FlutterForegroundTask.checkNotificationPermission();
    if (perm != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    return await FlutterForegroundTask.checkNotificationPermission() ==
        NotificationPermission.granted;
  }

  static Future<void> requestBatteryExemption() async {
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
  }

  static Future<bool> get isRunning => FlutterForegroundTask.isRunningService;

  static const _serviceIcon = NotificationIcon(
    metaDataName: 'io.github.danielferrarir.shannon.service_icon',
  );

  static Future<void> start() async {
    if (await FlutterForegroundTask.isRunningService) {
      // A service started by an older build keeps its old icon otherwise.
      await FlutterForegroundTask.updateService(notificationIcon: _serviceIcon);
      await FlutterForegroundTask.restartService();
      return;
    }
    await FlutterForegroundTask.startService(
      serviceId: 7799,
      serviceTypes: [ForegroundServiceTypes.remoteMessaging],
      notificationTitle: 'Shannon',
      notificationText: 'Connected for notifications',
      notificationIcon: _serviceIcon,
      callback: notifyServiceStartCallback,
    );
  }

  static Future<void> stop() => FlutterForegroundTask.stopService();

  /// Shows one cmux notification as an Android notification.
  static Future<void> show(Map<String, dynamic> n) async {
    final title = (n['title'] as String?)?.trim();
    final body = [
      n['subtitle'],
      n['body'],
    ].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');
    final tab = n['tab_title'] as String?;
    final id =
        (n['id'] as String? ?? '${DateTime.now().millisecondsSinceEpoch}')
            .hashCode &
        0x7fffffff;
    await plugin.show(
      id: id,
      title: title?.isNotEmpty == true ? title : 'Shannon',
      body: [
        if (body.isNotEmpty) body,
        if (tab != null && tab.isNotEmpty) tab,
      ].join('\n'),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          'Agent notifications',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          icon: '@drawable/ic_stat_shannon',
          color: const Color(0xFFF0965A), // the logo's amber
          styleInformation: BigTextStyleInformation(
            body.isEmpty ? (tab ?? '') : '$body${tab != null ? '\n$tab' : ''}',
          ),
          subText: tab,
          autoCancel: true,
        ),
      ),
      payload: jsonEncode({
        'workspace_id': n['workspace_id'],
        'surface_id': n['surface_id'],
        'id': n['id'],
      }),
    );
  }
}

@pragma('vm:entry-point')
void notifyServiceStartCallback() {
  FlutterForegroundTask.setTaskHandler(_EventsTaskHandler());
}

class _EventsTaskHandler extends TaskHandler {
  StreamSubscription<BridgeEvent>? _sub;
  bool _stopped = false;
  int _backoff = 1;
  DateTime _lastEvent = DateTime.now();

  /// The tab the app shows right now (null when it's in the background).
  String? _visibleSurface;

  /// Notification ids already alerted (or already unread when the Mac was
  /// paired), oldest first, so a reconnect alerts each one once. Saved per
  /// Mac, so a restart of the service (reboot, app update, app launch)
  /// still alerts what arrived while it was down.
  final _seen = <String>{};

  /// The Mac [_seen] belongs to; null until loaded.
  String? _seenFor;

  /// False until the first sync with this Mac, which only records what is
  /// already unread: on first pairing that's old news.
  bool _seeded = false;

  static const _kSeen = 'seen_notifications';

  /// Loads the ids saved for [conn], unless they're already loaded.
  Future<void> _loadSeen(BridgeConnection conn) async {
    if (_seenFor == conn.label) return;
    _seenFor = conn.label;
    _seen.clear();
    _seeded = false;
    try {
      final raw = await FlutterForegroundTask.getData<String>(key: _kSeen);
      final saved = raw == null ? null : jsonDecode(raw) as Map;
      if (saved != null && saved['mac'] == conn.label) {
        _seen.addAll((saved['ids'] as List).whereType<String>());
        _seeded = true;
      }
    } catch (_) {
      // Unreadable: treat it as a first pairing.
    }
  }

  Future<void> _saveSeen() async {
    final mac = _seenFor;
    if (mac == null) return;
    await FlutterForegroundTask.saveData(
      key: _kSeen,
      value: jsonEncode({'mac': mac, 'ids': _seen.toList()}),
    );
  }

  /// Records [id]; false if it was already seen.
  bool _markSeen(String id) {
    if (!_seen.add(id)) return false;
    if (_seen.length > 500) _seen.remove(_seen.first);
    return true;
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map && data.containsKey('visible_surface')) {
      _visibleSurface = data['visible_surface'] as String?;
    }
  }

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await NotifyService._initPlugin();
    _connect();
  }

  Future<void> _connect() async {
    if (_stopped) return;
    final conn = await BridgeConnection.loadForService();
    if (conn == null) {
      FlutterForegroundTask.updateService(notificationText: 'Not configured');
      return;
    }
    await _loadSeen(conn);
    if (_stopped) return;
    _sub?.cancel();
    _sub = bridgeEvents(conn).listen(
      (e) {
        _backoff = 1;
        _lastEvent = DateTime.now();
        if (e.event == 'hello') {
          FlutterForegroundTask.updateService(
            notificationTitle: 'Shannon',
            notificationText: 'Connected to ${conn.host}',
          );
          _catchUp(conn);
        } else if (e.event == 'notification') {
          final id = e.data['id'] as String?;
          if (id != null) {
            if (!_markSeen(id)) return;
            _saveSeen();
          }
          _alert(e.data);
          FlutterForegroundTask.sendDataToMain({'type': 'notification'});
        }
      },
      onError: (_) => _retry(conn),
      onDone: () => _retry(conn),
      cancelOnError: true,
    );
  }

  void _alert(Map<String, dynamic> n) {
    // Like cmux, no system alert for the tab you're looking at: the app
    // flashes it instead.
    final sid = n['surface_id'];
    if (sid == null || sid != _visibleSurface) NotifyService.show(n);
  }

  /// Events sent while the stream was down are lost, so after each
  /// (re)connect, alert the unread notifications not seen yet. The first
  /// sync with a newly paired Mac only records them: those are old news.
  Future<void> _catchUp(BridgeConnection conn) async {
    final client = BridgeClient(conn);
    try {
      final r = await client.rpc('notification.list');
      final list = ((r as Map)['notifications'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>());
      var fresh = false, changed = false;
      for (final n in list) {
        final id = n['id'] as String?;
        if (id == null || n['is_read'] == true || !_markSeen(id)) continue;
        changed = true;
        if (_seeded) {
          _alert(n);
          fresh = true;
        }
      }
      if (!_seeded || changed) {
        _seeded = true;
        await _saveSeen();
      }
      if (fresh) FlutterForegroundTask.sendDataToMain({'type': 'notification'});
    } catch (_) {
      // The next reconnect tries again.
    } finally {
      client.close();
    }
  }

  void _retry(BridgeConnection conn) {
    if (_stopped) return;
    FlutterForegroundTask.updateService(
      notificationText: 'Reconnecting to ${conn.host}…',
    );
    final delay = Duration(seconds: min(60, _backoff));
    _backoff = min(60, _backoff * 2);
    Future.delayed(delay, _connect);
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Watchdog: the stream should see a ping every 20s.
    if (DateTime.now().difference(_lastEvent) > const Duration(seconds: 90)) {
      _lastEvent = DateTime.now();
      _connect();
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _stopped = true;
    await _sub?.cancel();
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }
}
