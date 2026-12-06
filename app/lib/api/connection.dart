import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the cmux-bridge lives on the tailnet, and the bearer token for it.
class BridgeConnection {
  const BridgeConnection({
    required this.host,
    required this.port,
    required this.token,
  });

  final String host;
  final int port;
  final String token;

  Uri uri(String path, [Map<String, String>? query]) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: path,
    queryParameters: query,
  );

  String get label => '$host:$port';

  /// Parses a setup link printed by `shannon-bridge setup` / `pair`:
  /// `cmux-bridge://<host>:<port>?token=<token>` (also accepts `#token`).
  static BridgeConnection? parseSetupLink(String raw) {
    final s = raw.trim();
    if (!s.startsWith('cmux-bridge://')) return null;
    final u = Uri.tryParse(s.replaceFirst('cmux-bridge://', 'http://'));
    if (u == null || u.host.isEmpty) return null;
    final token =
        u.queryParameters['token'] ??
        (u.fragment.isNotEmpty ? u.fragment : null);
    if (token == null || token.isEmpty) return null;
    return BridgeConnection(
      host: u.host,
      port: u.hasPort ? u.port : 7799,
      token: token,
    );
  }

  static const _storage = FlutterSecureStorage();
  static const _kHost = 'bridge_host',
      _kPort = 'bridge_port',
      _kToken = 'bridge_token';

  static Future<BridgeConnection?> load() async {
    final host = await _storage.read(key: _kHost);
    final port = int.tryParse(await _storage.read(key: _kPort) ?? '');
    final token = await _storage.read(key: _kToken);
    if (host == null || host.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    return BridgeConnection(host: host, port: port ?? 7799, token: token);
  }

  Future<void> save() async {
    await _storage.write(key: _kHost, value: host);
    await _storage.write(key: _kPort, value: '$port');
    await _storage.write(key: _kToken, value: token);
    // The notification service runs in its own isolate; hand it the connection.
    await FlutterForegroundTask.saveData(
      key: 'bridge',
      value: '$host|$port|$token',
    );
  }

  static Future<void> clear() async {
    await _storage.deleteAll();
    await FlutterForegroundTask.removeData(key: 'bridge');
    // Pairing again starts afresh: what's unread then is old news.
    await FlutterForegroundTask.removeData(key: 'seen_notifications');
  }

  static Future<BridgeConnection?> loadForService() async {
    final v = await FlutterForegroundTask.getData<String>(key: 'bridge');
    if (v == null) return null;
    final parts = v.split('|');
    if (parts.length < 3) return null;
    return BridgeConnection(
      host: parts[0],
      port: int.tryParse(parts[1]) ?? 7799,
      token: parts.sublist(2).join('|'),
    );
  }
}
