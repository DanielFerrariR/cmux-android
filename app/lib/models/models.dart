import 'dart:ui' show Color;

Color? parseHexColor(Object? v) {
  if (v is! String) return null;
  var s = v.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length == 6) s = 'FF$s';
  if (s.length != 8) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(n);
}

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
bool _bool(Object? v) => v == true;
List<Map<String, dynamic>> _maps(Object? v) => v is List
    ? v
          .whereType<Map<Object?, Object?>>()
          .map((m) => m.cast<String, dynamic>())
          .toList()
    : const [];

/// The live cmux terminal theme (from `terminal.replay` → `terminal_theme`).
class TerminalTheme {
  TerminalTheme({
    required this.background,
    required this.foreground,
    required this.cursor,
    required this.cursorText,
    required this.palette,
    this.selectionBackground,
  });

  final Color background;
  final Color foreground;
  final Color cursor;
  final Color cursorText;
  final List<Color> palette;
  final Color? selectionBackground;

  static final fallback = TerminalTheme(
    background: const Color(0xFF0D0D0D),
    foreground: const Color(0xFFE6E6E6),
    cursor: const Color(0xFF4C8DFF),
    cursorText: const Color(0xFF0D0D0D),
    palette: const [],
  );

  static TerminalTheme? fromJson(Object? json) {
    if (json is! Map) return null;
    final bg = parseHexColor(json['background']);
    final fg = parseHexColor(json['foreground']);
    if (bg == null || fg == null) return null;
    final palette = (json['palette'] is List)
        ? (json['palette'] as List)
              .map(parseHexColor)
              .whereType<Color>()
              .toList()
        : <Color>[];
    return TerminalTheme(
      background: bg,
      foreground: fg,
      cursor: parseHexColor(json['cursor']) ?? fg,
      cursorText:
          parseHexColor(json['cursorText'] ?? json['cursor_text']) ?? bg,
      palette: palette,
      selectionBackground: parseHexColor(
        json['selectionBackground'] ?? json['selection_background'],
      ),
    );
  }

  Color paletteAt(int i, Color fallback) =>
      i >= 0 && i < palette.length ? palette[i] : fallback;

  /// Signature used to detect theme changes.
  String get signature =>
      '${background.toARGB32()}-${foreground.toARGB32()}-${cursor.toARGB32()}-${palette.take(16).map((c) => c.toARGB32()).join(",")}';
}

/// A tab (surface) inside a workspace.
class SurfaceInfo {
  SurfaceInfo({
    required this.id,
    required this.kind,
    required this.title,
    this.filePath,
    this.isFocused = false,
  });

  final String id;
  final String kind; // terminal | browser | markdown | ...
  final String title;
  final String? filePath;
  final bool isFocused;

  bool get isTerminal => kind == 'terminal';
  bool get isBrowser => kind == 'browser';
  bool get isMarkdown => kind == 'markdown';

  factory SurfaceInfo.fromJson(Map<String, dynamic> j) => SurfaceInfo(
    id: j['surface_id'] as String? ?? j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? j['type'] as String? ?? 'terminal',
    title: _str(j['title']) ?? 'untitled',
    filePath: _str(j['file_path']),
    isFocused: _bool(j['is_focused'] ?? j['focused']),
  );
}

class TerminalAgentInfo {
  TerminalAgentInfo({
    required this.id,
    this.agentSource,
    this.agentState,
    this.isReady = true,
    this.cwd,
  });
  final String id;
  final String? agentSource; // claude, codex, ...
  final String? agentState; // running, idle, needsInput, ...
  final bool isReady;
  final String? cwd;

  bool get needsInput {
    final s = agentState?.toLowerCase() ?? '';
    return s.contains('input') ||
        s.contains('question') ||
        s.contains('permission') ||
        s == 'waiting';
  }

  bool get isRunning {
    final s = agentState?.toLowerCase() ?? '';
    return s == 'running' || s == 'working' || s == 'busy';
  }

  factory TerminalAgentInfo.fromJson(Map<String, dynamic> j) =>
      TerminalAgentInfo(
        id: j['id'] as String? ?? '',
        agentSource: _str(j['agent_source']),
        agentState: _str(j['agent_state']),
        isReady: j['is_ready'] != false,
        cwd: _str(j['current_directory']),
      );
}

class GitBranch {
  GitBranch(this.branch, this.dirty);
  final String branch;
  final bool dirty;
}

/// A cmux workspace merged from `mobile.workspace.list` and `extension.sidebar.snapshot`.
class WorkspaceInfo {
  WorkspaceInfo({
    required this.id,
    required this.title,
    required this.surfaces,
    required this.terminals,
    this.description,
    this.customColor,
    this.isSelectedOnMac = false,
    this.unreadCount = 0,
    this.hasUnread = false,
    this.preview,
    this.cwd,
    this.isPinned = false,
    this.groupId,
    this.gitBranches = const [],
    this.ports = const [],
    this.pullRequests = const [],
    this.latestNotification,
    this.latestSubmitted,
    this.order = 0,
    this.statusEntries = const [],
  });

  final String id;
  final String title;
  final String? description;
  final Color? customColor;
  final bool isSelectedOnMac;
  final int unreadCount;
  final bool hasUnread;
  final String? preview;
  final String? cwd;
  final bool isPinned;
  final String? groupId;
  final List<SurfaceInfo> surfaces;
  final List<TerminalAgentInfo> terminals;
  final List<GitBranch> gitBranches;
  final List<int> ports;
  final List<String> pullRequests;
  final String? latestNotification;
  final String? latestSubmitted;
  final int order;

  /// cmux's sidebar status lines ("claude-code · Reading …", "Running").
  final List<StatusEntry> statusEntries;

  TerminalAgentInfo? agentFor(String surfaceId) {
    for (final t in terminals) {
      if (t.id == surfaceId) return t;
    }
    return null;
  }

  bool get anyNeedsInput => terminals.any((t) => t.needsInput);
  bool get anyRunning => terminals.any((t) => t.isRunning);

  /// Short agent status line, e.g. "Claude · Running".
  String? get agentStatus {
    for (final t in terminals) {
      if (t.agentSource != null && t.agentState != null) {
        return '${_titleCase(t.agentSource!)} · ${_humanState(t.agentState!)}';
      }
    }
    return null;
  }

  static WorkspaceInfo fromJson(
    Map<String, dynamic> j,
    Map<String, dynamic>? sidebar, {
    Object? statuses,
  }) {
    final sb = sidebar ?? const <String, dynamic>{};
    return WorkspaceInfo(
      id: j['id'] as String? ?? '',
      title: _str(j['title']) ?? _str(sb['title']) ?? 'workspace',
      description: _str(j['description']) ?? _str(sb['description']),
      customColor: parseHexColor(j['custom_color'] ?? sb['custom_color']),
      isSelectedOnMac: _bool(j['is_selected']) || _bool(sb['selected']),
      unreadCount: _int(j['unread_count'] ?? sb['unread_count']),
      hasUnread: _bool(j['has_unread']),
      preview: _str(j['preview']),
      cwd: _str(j['current_directory']) ?? _str(sb['current_directory']),
      isPinned: _bool(j['is_pinned']) || _bool(sb['pinned']),
      groupId: _str(j['group_id']),
      surfaces: _maps(j['surfaces']).map(SurfaceInfo.fromJson).toList(),
      terminals: _maps(j['terminals']).map(TerminalAgentInfo.fromJson).toList(),
      gitBranches: _maps(sb['git_branches'])
          .map(
            (b) => GitBranch(b['branch'] as String? ?? '', _bool(b['dirty'])),
          )
          .where((b) => b.branch.isNotEmpty)
          .toList(),
      ports: (sb['listening_ports'] is List)
          ? (sb['listening_ports'] as List)
                .map(
                  (p) =>
                      p is num ? p.toInt() : (p is Map ? _int(p['port']) : 0),
                )
                .where((p) => p > 0)
                .toList()
          : const [],
      pullRequests: (sb['pull_request_urls'] is List)
          ? (sb['pull_request_urls'] as List).whereType<String>().toList()
          : const [],
      latestNotification: _str(sb['latest_notification_text']),
      latestSubmitted:
          _str(sb['latest_submitted_message']) ??
          _str(sb['latest_conversation_message']),
      order: _int(sb['index'], 1 << 20),
      statusEntries: _maps(statuses)
          .map(StatusEntry.fromJson)
          .where((e) => e.value.isNotEmpty)
          .toList(),
    );
  }
}

/// One line of cmux's sidebar status, with its SF Symbol name and color.
class StatusEntry {
  const StatusEntry({
    required this.key,
    required this.value,
    this.icon,
    this.color,
  });
  final String key;
  final String value;
  final String? icon;
  final Color? color;

  factory StatusEntry.fromJson(Map<String, dynamic> j) => StatusEntry(
    key: _str(j['key']) ?? '',
    value: _str(j['value']) ?? '',
    icon: _str(j['icon']),
    color: parseHexColor(j['color']),
  );
}

String _titleCase(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String _humanState(String s) {
  switch (s) {
    case 'needsInput':
    case 'needs_input':
      return 'Needs input';
    default:
      return _titleCase(s.replaceAll('_', ' '));
  }
}

class CmuxNotification {
  CmuxNotification({
    required this.id,
    this.title,
    this.subtitle,
    this.body,
    this.tabTitle,
    this.workspaceId,
    this.surfaceId,
    this.isRead = false,
  });

  final String id;
  final String? title;
  final String? subtitle;
  final String? body;
  final String? tabTitle;
  final String? workspaceId;
  final String? surfaceId;
  final bool isRead;

  factory CmuxNotification.fromJson(Map<String, dynamic> j) => CmuxNotification(
    id: j['id'] as String? ?? '',
    title: _str(j['title']),
    subtitle: _str(j['subtitle']),
    body: _str(j['body']),
    tabTitle: _str(j['tab_title']),
    workspaceId: _str(j['workspace_id']),
    surfaceId: _str(j['surface_id']),
    isRead: _bool(j['is_read']),
  );
}

/// cmux's sidebar colors (Selection Highlight, Notification Badge, Pane
/// Flash). Null means "not set": cmux then uses its accent color.
class SidebarAppearance {
  const SidebarAppearance({
    this.selection,
    this.badge,
    this.flash,
    this.accent,
  });
  final Color? selection;
  final Color? badge;
  final Color? flash;

  /// cmux's app accent (`app.accentColor`); null is cmux blue.
  final Color? accent;

  static SidebarAppearance fromJson(Object? j) {
    if (j is! Map) return const SidebarAppearance();
    return SidebarAppearance(
      selection: parseHexColor(j['selection']),
      badge: parseHexColor(j['badge']),
      flash: parseHexColor(j['flash']),
      accent: parseHexColor(j['accent']),
    );
  }

  Map<String, String?> toJson() => {
    'selection': _hex(selection),
    'badge': _hex(badge),
    'flash': _hex(flash),
    'accent': _hex(accent),
  };

  static String? _hex(Color? c) => c == null
      ? null
      : '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  String get signature => toJson().values.join('|');
}

/// A cmux workspace group (the folder rows in the sidebar). Its anchor is the
/// workspace cmux shows as the group's own header row.
class WorkspaceGroup {
  WorkspaceGroup({
    required this.id,
    required this.name,
    required this.anchorId,
    required this.memberIds,
    this.collapsed = false,
  });
  final String id;
  final String name;
  final String? anchorId;
  final List<String> memberIds;
  final bool collapsed;

  static WorkspaceGroup? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String) return null;
    return WorkspaceGroup(
      id: id,
      name: (j['name'] as String?)?.trim().isNotEmpty ?? false
          ? j['name'] as String
          : 'Group',
      anchorId: j['anchor_workspace_id'] as String?,
      memberIds: [
        for (final m in (j['member_workspace_ids'] as List? ?? const []))
          if (m is String) m,
      ],
      collapsed: j['is_collapsed'] == true,
    );
  }
}

/// Full bridge state snapshot (`GET /state`).
class CmuxState {
  CmuxState({
    required this.workspaces,
    required this.notifications,
    this.theme,
    this.appearance = const SidebarAppearance(),
    this.groups = const [],
  });
  final List<WorkspaceGroup> groups;

  WorkspaceGroup? group(String? id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  final List<WorkspaceInfo> workspaces;
  final List<CmuxNotification> notifications;
  final TerminalTheme? theme;
  final SidebarAppearance appearance;

  factory CmuxState.fromJson(Map<String, dynamic> j) {
    final wsList = _maps((j['workspaces'] as Map?)?['workspaces']);
    final sidebarById = <String, Map<String, dynamic>>{};
    for (final s in _maps((j['sidebar'] as Map?)?['workspaces'])) {
      final id = s['id'];
      if (id is String) sidebarById[id] = s;
    }
    final workspaces = wsList
        .map(
          (w) => WorkspaceInfo.fromJson(
            w,
            sidebarById[w['id']],
            statuses: (j['statuses'] as Map?)?[w['id']],
          ),
        )
        .toList();
    final indexed = workspaces.asMap().entries.toList()
      ..sort((a, b) {
        final c = a.value.order.compareTo(b.value.order);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return CmuxState(
      workspaces: indexed.map((e) => e.value).toList(),
      notifications: _maps(j['notifications'])
          .map(CmuxNotification.fromJson)
          .toList(),
      theme: TerminalTheme.fromJson(j['theme']),
      appearance: SidebarAppearance.fromJson(j['appearance']),
      groups: [
        for (final g in _maps((j['workspaces'] as Map?)?['groups']))
          ?WorkspaceGroup.fromJson(g),
      ],
    );
  }

  WorkspaceInfo? workspace(String? id) {
    for (final w in workspaces) {
      if (w.id == id) return w;
    }
    return null;
  }

  int unreadForSurface(String surfaceId) =>
      notifications.where((n) => !n.isRead && n.surfaceId == surfaceId).length;
}

// ---------------------------------------------------------------------------
// Render grid (cmux.render-grid.v1)
// ---------------------------------------------------------------------------

class CellStyle {
  CellStyle({
    this.foreground,
    this.background,
    this.backgroundIsDefault = true,
    this.bold = false,
    this.italic = false,
    this.faint = false,
    this.underline = false,
    this.strikethrough = false,
    this.inverse = false,
    this.invisible = false,
  });

  final Color? foreground;
  final Color? background;
  final bool backgroundIsDefault;
  final bool bold, italic, faint, underline, strikethrough, inverse, invisible;

  factory CellStyle.fromJson(Map<String, dynamic> j) => CellStyle(
    foreground: parseHexColor(j['foreground']),
    background: parseHexColor(j['background']),
    backgroundIsDefault: (j['background_source'] ?? 'default') == 'default',
    bold: _bool(j['bold']),
    italic: _bool(j['italic']),
    faint: _bool(j['faint']),
    underline:
        j['underline'] != null &&
        j['underline'] != false &&
        j['underline'] != 'none',
    strikethrough: _bool(j['strikethrough']),
    inverse: _bool(j['inverse']),
    invisible: _bool(j['invisible']),
  );
}

class GridSpan {
  GridSpan(this.row, this.column, this.text, this.styleId, this.cellWidth);
  final int row;
  final int column;
  final String text;
  final int styleId;
  final int cellWidth;

  factory GridSpan.fromJson(Map<String, dynamic> j) => GridSpan(
    _int(j['row']),
    _int(j['column']),
    j['text'] as String? ?? '',
    _int(j['style_id']),
    _int(j['cell_width'], (j['text'] as String? ?? '').length),
  );
}

class GridCursor {
  GridCursor({
    required this.row,
    required this.column,
    required this.visible,
    required this.style,
  });
  final int row;
  final int column;
  final bool visible;
  final String style;
}

class RenderGrid {
  RenderGrid({
    required this.columns,
    required this.rows,
    required this.spans,
    required this.scrollbackSpans,
    required this.scrollbackRows,
    required this.styles,
    required this.renderRevision,
    this.cursor,
    this.theme,
    this.background,
    this.foreground,
    this.activeScreen = 'primary',
  });

  final int columns;
  final int rows;
  final List<GridSpan> spans;
  final List<GridSpan> scrollbackSpans;
  final int scrollbackRows;
  final Map<int, CellStyle> styles;
  final int renderRevision;
  final GridCursor? cursor;
  final TerminalTheme? theme;
  final Color? background;
  final Color? foreground;
  final String activeScreen;

  static RenderGrid? fromReplay(Map<String, dynamic> result) {
    final g = result['render_grid'];
    if (g is! Map) return null;
    final grid = g.cast<String, dynamic>();
    final styles = <int, CellStyle>{};
    for (final s in _maps(grid['styles'])) {
      styles[_int(s['id'])] = CellStyle.fromJson(s);
    }
    final c = grid['cursor'];
    return RenderGrid(
      columns: _int(grid['columns'], _int(result['columns'], 80)),
      rows: _int(grid['rows'], _int(result['rows'], 24)),
      spans: _maps(grid['row_spans']).map(GridSpan.fromJson).toList(),
      scrollbackSpans: _maps(grid['scrollback_spans'])
          .map(GridSpan.fromJson)
          .toList(),
      scrollbackRows: _int(grid['scrollback_rows']),
      styles: styles,
      renderRevision: _int(grid['render_revision']),
      cursor: c is Map
          ? GridCursor(
              row: _int(c['row']),
              column: _int(c['column']),
              visible: c['visible'] != false,
              style: c['style'] as String? ?? 'block',
            )
          : null,
      theme: TerminalTheme.fromJson(
        grid['terminal_theme'] ?? grid['terminal_config_theme'],
      ),
      background: parseHexColor(grid['terminal_background']),
      foreground: parseHexColor(grid['terminal_foreground']),
      activeScreen: grid['active_screen'] as String? ?? 'primary',
    );
  }

  /// Signature to skip repaints when nothing changed.
  String get signature {
    final b = StringBuffer('$columns x $rows r$renderRevision ');
    if (cursor != null) {
      b.write('c${cursor!.row},${cursor!.column},${cursor!.visible} ');
    }
    b.write(spans.length);
    b.write(':');
    b.write(scrollbackRows);
    for (final s in spans) {
      b.write('|${s.row},${s.column},${s.styleId},${s.text.hashCode}');
    }
    return b.toString();
  }
}

/// One entry of an agent conversation, from the bridge's /transcript.
class TranscriptMessage {
  TranscriptMessage({
    required this.role,
    this.text = '',
    this.name = '',
    this.summary = '',
    this.error = false,
  });

  /// user, assistant, tool or event.
  final String role;
  final String text;

  /// Tool name and one-line summary (role == tool).
  final String name;
  final String summary;
  final bool error;

  factory TranscriptMessage.fromJson(Map<String, dynamic> j) =>
      TranscriptMessage(
        role: j['role'] as String? ?? 'event',
        text: j['text'] as String? ?? '',
        name: j['name'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        error: j['error'] == true,
      );
}

/// A running subagent of a Claude Code session, from the bridge's
/// /transcript, like the list Claude shows while it waits for them.
class SubAgent {
  const SubAgent({required this.id, required this.name, this.description = ''});

  final String id;

  /// The agent's type or name, e.g. "build-qa".
  final String name;
  final String description;

  factory SubAgent.fromJson(Map<String, dynamic> j) => SubAgent(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? 'agent',
    description: j['description'] as String? ?? '',
  );

  static List<SubAgent> listFrom(Object? json) => [
    for (final a in (json as List? ?? const []))
      if (a is Map) SubAgent.fromJson(a.cast()),
  ].where((a) => a.id.isNotEmpty).toList();
}
