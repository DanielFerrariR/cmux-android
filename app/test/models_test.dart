import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shannon/api/connection.dart';
import 'package:shannon/models/models.dart';

// Shapes follow real cmux socket replies (mobile.workspace.list,
// extension.sidebar.snapshot, terminal.replay → cmux.render-grid.v1).
final _replay = <String, dynamic>{
  'columns': 50,
  'rows': 3,
  'render_grid': {
    'format': 'cmux.render-grid.v1',
    'columns': 50,
    'rows': 3,
    'render_revision': 7,
    'active_screen': 'primary',
    'cursor': {
      'row': 1,
      'column': 28,
      'visible': true,
      'style': 'block',
      'blinking': true,
    },
    'row_spans': [
      {
        'row': 0,
        'column': 0,
        'cell_width': 11,
        'style_id': 0,
        'text': 'Last login:',
      },
      {
        'row': 1,
        'column': 0,
        'cell_width': 19,
        'style_id': 0,
        'text': '~/Projects/demo   ',
      },
      {
        'row': 1,
        'column': 19,
        'cell_width': 6,
        'style_id': 1,
        'text': '(main)',
      },
    ],
    'scrollback_rows': 1,
    'scrollback_spans': [
      {'row': 0, 'column': 0, 'cell_width': 3, 'style_id': 0, 'text': 'old'},
    ],
    'styles': [
      {
        'id': 0,
        'foreground': '#45EB45',
        'background': '#0D0D0D',
        'background_source': 'default',
        'bold': false,
      },
      {
        'id': 1,
        'foreground': '#00AFFF',
        'background': '#0D0D0D',
        'background_source': 'default',
        'bold': true,
        'inverse': false,
      },
    ],
    'terminal_background': '#0D0D0D',
    'terminal_foreground': '#45EB45',
    'terminal_theme': {
      'background': '#0D0D0D',
      'foreground': '#45EB45',
      'cursor': '#45EB45',
      'cursorText': '#0D0D0D',
      'palette': ['#262626', '#DE5454', '#45EB45', '#F7BF2B', '#4066F2'],
    },
  },
};

final _state = <String, dynamic>{
  'workspaces': {
    'groups': <Object?>[],
    'workspaces': [
      {
        'id': 'WS-B',
        'title': 'second',
        'is_selected': false,
        'unread_count': 0,
        'surfaces': [
          {
            'surface_id': 'S-3',
            'kind': 'terminal',
            'title': 'zsh',
            'is_focused': true,
            'file_path': null,
          },
        ],
        'terminals': [
          {
            'id': 'S-3',
            'agent_source': null,
            'agent_state': null,
            'is_ready': true,
          },
        ],
      },
      {
        'id': 'WS-A',
        'title': 'first',
        'is_selected': true,
        'unread_count': 1,
        'custom_color': '#FF8800',
        'surfaces': [
          {
            'surface_id': 'S-1',
            'kind': 'terminal',
            'title': 'claude',
            'is_focused': true,
          },
          {
            'surface_id': 'S-2',
            'kind': 'markdown',
            'title': 'README.md',
            'file_path': '/tmp/README.md',
          },
          {'surface_id': 'S-4', 'kind': 'browser', 'title': 'Example'},
        ],
        'terminals': [
          {
            'id': 'S-1',
            'agent_source': 'claude',
            'agent_state': 'needsInput',
            'is_ready': true,
          },
        ],
      },
    ],
  },
  'sidebar': {
    'workspaces': [
      {
        'id': 'WS-A',
        'index': 0,
        'git_branches': [
          {'branch': 'main', 'dirty': true},
        ],
        'listening_ports': [3000],
        'pull_request_urls': ['https://github.com/o/r/pull/42'],
        'latest_notification_text': 'Claude is waiting',
      },
      {'id': 'WS-B', 'index': 1, 'git_branches': <Object?>[]},
    ],
  },
  'notifications': [
    {
      'id': 'N1',
      'title': 'Claude question',
      'surface_id': 'S-1',
      'workspace_id': 'WS-A',
      'is_read': false,
    },
  ],
  'theme': {
    'background': '#101010',
    'foreground': '#EEEEEE',
    'cursor': '#4C8DFF',
    'palette': <Object?>[],
  },
};

void main() {
  test('parses colors', () {
    expect(parseHexColor('#0D0D0D'), const Color(0xFF0D0D0D));
    expect(parseHexColor('#abc'), const Color(0xFFAABBCC));
    expect(parseHexColor('nope'), isNull);
  });

  test('parses the render grid', () {
    final g = RenderGrid.fromReplay(_replay)!;
    expect(g.columns, 50);
    expect(g.rows, 3);
    expect(g.renderRevision, 7);
    expect(g.spans, hasLength(3));
    expect(g.spans[2].text, '(main)');
    expect(g.styles[1]!.bold, isTrue);
    expect(g.styles[1]!.foreground, const Color(0xFF00AFFF));
    expect(g.cursor!.column, 28);
    expect(g.scrollbackRows, 1);
    expect(g.theme!.background, const Color(0xFF0D0D0D));
    expect(
      g.theme!.paletteAt(1, const Color(0x00000000)),
      const Color(0xFFDE5454),
    );
  });

  test('render grid signature changes with content', () {
    final a = RenderGrid.fromReplay(_replay)!;
    final changed = Map<String, dynamic>.from(_replay);
    final grid = Map<String, dynamic>.from(_replay['render_grid'] as Map);
    grid['cursor'] = {
      'row': 1,
      'column': 29,
      'visible': true,
      'style': 'block',
    };
    changed['render_grid'] = grid;
    final b = RenderGrid.fromReplay(changed)!;
    expect(a.signature, isNot(b.signature));
    expect(a.signature, RenderGrid.fromReplay(_replay)!.signature);
  });

  test(
    'parses state, merges sidebar info and orders like the cmux sidebar',
    () {
      final s = CmuxState.fromJson(_state);
      expect(s.workspaces.map((w) => w.id), ['WS-A', 'WS-B']);
      final a = s.workspace('WS-A')!;
      expect(a.isSelectedOnMac, isTrue);
      expect(a.customColor, const Color(0xFFFF8800));
      expect(a.surfaces.map((x) => x.kind), [
        'terminal',
        'markdown',
        'browser',
      ]);
      expect(a.surfaces[1].filePath, '/tmp/README.md');
      expect(a.gitBranches.single.branch, 'main');
      expect(a.gitBranches.single.dirty, isTrue);
      expect(a.ports, [3000]);
      expect(a.pullRequests.single, contains('/pull/42'));
      expect(a.anyNeedsInput, isTrue);
      expect(a.agentStatus, 'Claude · Needs input');
      expect(s.unreadForSurface('S-1'), 1);
      expect(s.theme!.background, const Color(0xFF101010));
    },
  );

  test('theme signature tracks color changes', () {
    final a = TerminalTheme.fromJson({
      'background': '#000000',
      'foreground': '#FFFFFF',
    })!;
    final b = TerminalTheme.fromJson({
      'background': '#000000',
      'foreground': '#EEEEEE',
    })!;
    expect(a.signature, isNot(b.signature));
  });

  test('parses setup links', () {
    final c = BridgeConnection.parseSetupLink(
      'cmux-bridge://my-mac.tail1234.ts.net:7799?token=abc123',
    )!;
    expect(c.host, 'my-mac.tail1234.ts.net');
    expect(c.port, 7799);
    expect(c.token, 'abc123');
    expect(
      BridgeConnection.parseSetupLink('cmux-bridge://100.64.0.1#tok')!.port,
      7799,
    );
    expect(BridgeConnection.parseSetupLink('https://example.com'), isNull);
    expect(BridgeConnection.parseSetupLink('cmux-bridge://host'), isNull);
  });

  test('parses workspace groups with their anchor and members', () {
    final s = CmuxState.fromJson({
      'workspaces': {
        'workspaces': [
          {'id': 'A', 'title': 'Group 1', 'group_id': 'G'},
          {'id': 'B', 'title': 'one', 'group_id': 'G'},
          {'id': 'C', 'title': 'loose'},
        ],
        'groups': [
          {
            'id': 'G',
            'name': 'Group 1',
            'anchor_workspace_id': 'A',
            'member_workspace_ids': ['A', 'B'],
            'is_collapsed': false,
          },
        ],
      },
    });
    final g = s.group('G')!;
    expect(g.name, 'Group 1');
    expect(g.anchorId, 'A');
    expect(g.memberIds, ['A', 'B']);
    expect(s.group(null), isNull);
    expect(s.workspace('C')!.groupId, isNull);
  });
}
