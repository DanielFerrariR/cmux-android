import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'connection.dart';

class BridgeException implements Exception {
  BridgeException(this.message, {this.code, this.status});
  final String message;
  final String? code;
  final int? status;

  bool get isUnauthorized => status == 401;

  @override
  String toString() => message;
}

/// HTTP client for cmux-bridge.
class BridgeClient {
  BridgeClient(this.conn) : _http = http.Client();

  final BridgeConnection conn;
  final http.Client _http;

  Map<String, String> get _headers => {
    'authorization': 'Bearer ${conn.token}',
    'content-type': 'application/json',
  };

  void close() => _http.close();

  dynamic _decode(http.Response r) {
    Map<String, dynamic>? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw BridgeException(
        'Bad response from bridge (HTTP ${r.statusCode})',
        status: r.statusCode,
      );
    }
    if (r.statusCode != 200 || body['ok'] != true) {
      final err = (body['error'] as Map?) ?? const {};
      throw BridgeException(
        err['message'] as String? ?? 'HTTP ${r.statusCode}',
        code: err['code'] as String?,
        status: r.statusCode,
      );
    }
    return body['result'] ?? body;
  }

  Future<dynamic> _get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      final r = await _http
          .get(conn.uri(path, query), headers: _headers)
          .timeout(timeout);
      return _decode(r);
    } on TimeoutException {
      throw BridgeException(
        'Timed out reaching ${conn.label}. Is Tailscale connected?',
      );
    } on http.ClientException catch (e) {
      throw BridgeException('Cannot reach ${conn.label}: ${e.message}');
    }
  }

  Future<dynamic> _post(
    String path,
    Object? body, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final r = await _http
          .post(conn.uri(path), headers: _headers, body: jsonEncode(body ?? {}))
          .timeout(timeout);
      return _decode(r);
    } on TimeoutException {
      throw BridgeException(
        'Timed out reaching ${conn.label}. Is Tailscale connected?',
      );
    } on http.ClientException catch (e) {
      throw BridgeException('Cannot reach ${conn.label}: ${e.message}');
    }
  }

  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> health() async {
    try {
      final r = await _http
          .get(conn.uri('/health'), headers: _headers)
          .timeout(const Duration(seconds: 6));
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (r.statusCode == 401) {
        throw BridgeException('Wrong token', status: 401);
      }
      return body;
    } on TimeoutException {
      throw BridgeException(
        'Timed out reaching ${conn.label}. Is Tailscale connected on this phone?',
      );
    } on http.ClientException catch (e) {
      throw BridgeException('Cannot reach ${conn.label}: ${e.message}');
    }
  }

  Future<dynamic> rpc(String method, [Map<String, dynamic>? params]) =>
      _post('/rpc', {'method': method, 'params': params ?? {}});

  Future<CmuxState> state() async {
    final r = await _get('/state');
    return CmuxState.fromJson((r as Map).cast<String, dynamic>());
  }

  Future<TerminalTheme?> theme({bool refresh = false}) async {
    final r = await _get('/theme', query: refresh ? {'refresh': '1'} : null);
    return TerminalTheme.fromJson((r as Map)['theme']);
  }

  // Terminal -----------------------------------------------------------------

  /// The terminal's screen and scrollback. Without a viewport it is
  /// read-only and the Mac terminal keeps its size. With [clientId],
  /// [columns] and [rows] the phone joins as a viewer of that size, and cmux
  /// sizes the terminal to it (Fit to phone).
  Future<Map<String, dynamic>> replay(
    String surfaceId, {
    int scrollback = 300,
    String? clientId,
    int? columns,
    int? rows,
  }) async {
    final params = <String, dynamic>{
      'surface_id': surfaceId,
      'anchor': 'screen',
      'max_scrollback_rows': scrollback,
    };
    if (clientId != null && columns != null && rows != null) {
      params.addAll({
        'client_id': clientId,
        'viewport_columns': columns,
        'viewport_rows': rows,
        'device_kind': 'iphone', // the handheld kind cmux knows
        'device_name': 'Android phone',
        'device_id': clientId,
      });
    }
    final r = await rpc('terminal.replay', params);
    return (r as Map).cast<String, dynamic>();
  }

  /// Leaves the viewer joined by [replay], so the Mac terminal gets its size
  /// back.
  Future<void> releaseViewport(String surfaceId, String clientId) async {
    try {
      await rpc('terminal.participant.disconnect', {
        'surface_id': surfaceId,
        'participant_id': 'mobile:$clientId',
        'client_id': clientId,
      });
    } catch (_) {
      // Best effort: cmux also drops viewers that stop reporting.
    }
  }

  Future<void> sendText(String surfaceId, String text) =>
      rpc('surface.send_text', {'surface_id': surfaceId, 'text': text});

  Future<void> sendKey(String surfaceId, String key) =>
      rpc('surface.send_key', {'surface_id': surfaceId, 'key': key});

  Future<void> paste(String surfaceId, String text) =>
      rpc('terminal.paste', {'surface_id': surfaceId, 'text': text});

  Future<Map<String, dynamic>> inputState(String surfaceId) async {
    final r = await rpc('surface.input_state', {'surface_id': surfaceId});
    return (r as Map).cast<String, dynamic>();
  }

  // Structure ----------------------------------------------------------------

  /// [after] places it right after that workspace, inside [groupId] when
  /// it's in a group, like cmux's "after current" placement.
  Future<dynamic> createWorkspace({
    String? cwd,
    String? after,
    String? groupId,
  }) => rpc('workspace.create', {
    if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
    if (groupId != null) ...{
      'group_id': groupId,
      'group_placement': 'afterCurrent',
      'group_reference_workspace_id': ?after,
    },
    'focus': false,
  });

  Future<dynamic> renameWorkspace(String workspaceId, String title) =>
      rpc('workspace.rename', {'workspace_id': workspaceId, 'title': title});

  // Workspace groups (cmux's sidebar folders) -----------------------------------

  /// A new group named [name]. With [workspaceIds] it gathers those
  /// workspaces; without, cmux makes it an empty group with its own
  /// workspace starting in [cwd].
  Future<dynamic> createGroup(
    String name, {
    List<String> workspaceIds = const [],
    String? cwd,
  }) => rpc('workspace.group.create', {
    'name': name,
    if (workspaceIds.isNotEmpty) 'child_workspace_ids': workspaceIds,
    if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
  });

  Future<dynamic> addToGroup(String groupId, String workspaceId) => rpc(
    'workspace.group.add',
    {'group_id': groupId, 'workspace_id': workspaceId},
  );

  Future<dynamic> removeFromGroup(String workspaceId) =>
      rpc('workspace.group.remove', {'workspace_id': workspaceId});

  Future<dynamic> renameGroup(String groupId, String name) =>
      rpc('workspace.group.rename', {'group_id': groupId, 'name': name});

  /// Dissolves the group; its workspaces stay open.
  Future<dynamic> ungroup(String groupId) =>
      rpc('workspace.group.ungroup', {'group_id': groupId});

  /// Like [closeSurface], forced: the phone has already asked.
  Future<dynamic> closeWorkspace(String workspaceId) =>
      rpc('workspace.close', {'workspace_id': workspaceId, 'force': true});

  Future<dynamic> selectWorkspaceOnMac(String workspaceId) =>
      rpc('workspace.select', {'workspace_id': workspaceId});

  Future<dynamic> newTerminal(String workspaceId) => rpc('surface.create', {
    'workspace_id': workspaceId,
    'type': 'terminal',
    'focus': false,
  });

  /// Moves a workspace before or after another one. cmux keeps group
  /// members inside their group.
  Future<dynamic> reorderWorkspace(
    String id, {
    String? before,
    String? after,
  }) => rpc('workspace.reorder', {
    'workspace_id': id,
    'before_workspace_id': ?before,
    'after_workspace_id': ?after,
  });

  /// Moves a whole group before or after another group.
  Future<dynamic> moveGroup(String id, {String? before, String? after}) => rpc(
    'workspace.group.move',
    {'group_id': id, 'before_group_id': ?before, 'after_group_id': ?after},
  );

  /// Opens [url] in a new browser tab; returns its surface id.
  Future<String?> newBrowser(String workspaceId, String url) async {
    final r = await rpc('surface.create', {
      'workspace_id': workspaceId,
      'type': 'browser',
      'url': url,
      'focus': false,
    });
    return r is Map ? r['surface_id'] as String? : null;
  }

  /// The phone asks for confirmation first, so this also closes tabs with a
  /// running program (cmux otherwise refuses with confirmation_required).
  Future<dynamic> closeSurface(String surfaceId) =>
      rpc('surface.close', {'surface_id': surfaceId, 'force': true});

  Future<dynamic> renameSurface(String surfaceId, String title) => rpc(
    'tab.action',
    {'surface_id': surfaceId, 'action': 'rename', 'title': title},
  );

  Future<void> markRead(String notificationId) async {
    try {
      await rpc('notification.mark_read', {'id': notificationId});
    } catch (_) {}
  }

  /// Dismisses a tab's notifications, as clicking its pane does on the Mac.
  /// Marking them read isn't enough: cmux keeps the pane's ring while a
  /// notification exists, read or not.
  Future<void> clearSurfaceNotifications(
    String workspaceId,
    String surfaceId,
  ) async {
    try {
      // cmux takes the workspace as tab_id; surface_id narrows it to the tab.
      await rpc('notification.clear', {
        'tab_id': workspaceId,
        'surface_id': surfaceId,
      });
    } catch (_) {}
  }

  // Markdown / browser / snapshots ----------------------------------------------

  /// The agent conversation running in a terminal ({available, version,
  /// messages, agents} or {unchanged: true} when [since] is still current).
  /// With [agent], the conversation of that subagent of the session.
  Future<Map<String, dynamic>> transcript(
    String surfaceId, {
    String? since,
    String? agent,
  }) async {
    final r = await _get(
      '/transcript',
      query: {'surface_id': surfaceId, 'since': ?since, 'agent': ?agent},
    );
    return (r as Map).cast<String, dynamic>();
  }

  /// The compose box's "/" list ([kind] commands) or "@" list ([kind]
  /// files) for the folder a terminal works in.
  Future<Map<String, dynamic>> completions(
    String surfaceId,
    String kind,
  ) async {
    final r = await _get(
      '/complete',
      query: {'surface_id': surfaceId, 'kind': kind},
    );
    return (r as Map).cast<String, dynamic>();
  }

  /// Sends an attachment to the Mac and returns where it was saved
  /// ({path, name, size}).
  Future<Map<String, dynamic>> upload(String name, List<int> bytes) async {
    try {
      final r = await _http
          .post(
            conn.uri('/upload', {'name': name}),
            headers: {..._headers, 'content-type': 'application/octet-stream'},
            body: bytes,
          )
          .timeout(const Duration(seconds: 120));
      return (_decode(r) as Map).cast<String, dynamic>();
    } on TimeoutException {
      throw BridgeException('Upload timed out. Is Tailscale connected?');
    } on http.ClientException catch (e) {
      throw BridgeException('Cannot reach ${conn.label}: ${e.message}');
    }
  }

  /// Deletes an attachment that was never sent.
  Future<void> deleteUpload(String path) =>
      _post('/upload/delete', {'path': path});

  /// An uploaded image, for thumbnails; use with [authHeaders].
  Uri uploadUrl(String path) => conn.uri('/upload/file', {'path': path});

  Map<String, String> get authHeaders => {
    'authorization': 'Bearer ${conn.token}',
  };

  Future<Map<String, dynamic>> markdown(String surfaceId) async {
    final r = await _get('/markdown', query: {'surface_id': surfaceId});
    return (r as Map).cast<String, dynamic>();
  }

  // Browser tabs are shown from the bridge's hidden phone-sized copy of the
  // page (bridge/phone-browser.mjs), so the Mac's own tab never changes.

  /// A frame of the copy at [width]×[height] logical pixels.
  Future<Map<String, dynamic>> browserShot(
    String surfaceId, {
    required double width,
    required double height,
    required double dpr,
  }) async {
    final r = await _post('/phone-browser/shot', {
      'surface_id': surfaceId,
      'width': width,
      'height': height,
      'dpr': dpr,
    }, timeout: const Duration(seconds: 25));
    return (r as Map).cast<String, dynamic>();
  }

  Future<dynamic> browserTap(String surfaceId, double x, double y) =>
      _post('/phone-browser/tap', {'surface_id': surfaceId, 'x': x, 'y': y});

  Future<dynamic> browserScroll(String surfaceId, double dx, double dy) =>
      _post('/phone-browser/scroll', {
        'surface_id': surfaceId,
        'dx': dx,
        'dy': dy,
      });

  Future<dynamic> browserType(String surfaceId, String text) =>
      _post('/phone-browser/type', {'surface_id': surfaceId, 'text': text});

  Future<dynamic> browserPress(String surfaceId, String key) =>
      _post('/phone-browser/key', {'surface_id': surfaceId, 'key': key});

  Future<dynamic> browserNav(String surfaceId, String action, {String? url}) =>
      _post('/phone-browser/nav', {
        'surface_id': surfaceId,
        'action': action,
        'url': ?url,
      });

  Future<String?> windowShot() async {
    final r = await _post(
      '/window/shot',
      {},
      timeout: const Duration(seconds: 20),
    );
    return (r as Map)['image_base64'] as String?;
  }
}

/// Minimal Server-Sent Events reader for `GET /events`.
class BridgeEvent {
  BridgeEvent(this.event, this.data);
  final String event;
  final Map<String, dynamic> data;
}

Stream<BridgeEvent> bridgeEvents(BridgeConnection conn) async* {
  final client = http.Client();
  try {
    final req = http.Request('GET', conn.uri('/events'))
      ..headers['authorization'] = 'Bearer ${conn.token}'
      ..headers['accept'] = 'text/event-stream';
    final resp = await client.send(req).timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw BridgeException(
        'events: HTTP ${resp.statusCode}',
        status: resp.statusCode,
      );
    }
    var event = 'message';
    final data = StringBuffer();
    // Server pings every 20s; treat 60s of silence as a dead connection.
    final lines = resp.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 60));
    await for (final line in lines) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          Map<String, dynamic> parsed;
          try {
            parsed = (jsonDecode(data.toString()) as Map)
                .cast<String, dynamic>();
          } catch (_) {
            parsed = {};
          }
          yield BridgeEvent(event, parsed);
        }
        event = 'message';
        data.clear();
      } else if (line.startsWith('event:')) {
        event = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(line.substring(5).trim());
      }
    }
  } finally {
    client.close();
  }
}
