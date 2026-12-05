import 'package:shannon/models/models.dart';
import 'package:shannon/screens/sidebar_order.dart';
import 'package:flutter_test/flutter_test.dart';

// A sidebar: group G (anchor g, members a, b), then loose x, y.
CmuxState _state({bool collapsed = false}) {
  WorkspaceInfo ws(String id, [String? group]) => WorkspaceInfo(
    id: id,
    title: id,
    surfaces: const [],
    terminals: const [],
    groupId: group,
  );
  return CmuxState(
    workspaces: [ws('g', 'G'), ws('a', 'G'), ws('b', 'G'), ws('x'), ws('y')],
    notifications: const [],
    groups: [
      WorkspaceGroup(
        id: 'G',
        name: 'G',
        anchorId: 'g',
        memberIds: const ['g', 'a', 'b'],
        collapsed: collapsed,
      ),
    ],
  );
}

String _show(List<TopItem> top) => top
    .map(
      (t) => switch (t) {
        TopGroup(:final groupId, :final members) =>
          '$groupId[${members.join(',')}]',
        TopLoose(:final workspaceId) => workspaceId,
      },
    )
    .join(' ');

bool _open(WorkspaceGroup g) => false;

void main() {
  // Rows: 0 G-header, 1 a, 2 b, 3 x, 4 y.
  test('rows show members under their header', () {
    final rows = sidebarRows(_state(), _open);
    expect(rows.map((r) => r.isHeader ? 'H' : r.workspace).toList(), [
      'H',
      'a',
      'b',
      'x',
      'y',
    ]);
  });

  test('a loose workspace dropped between members joins the group', () {
    // y (4) to between a and b: index 2 in the list without y.
    expect(_show(dropResult(_state(), _open, 4, 2)), 'G[a,y,b] x');
  });

  test('a loose workspace dropped under the header joins at the top', () {
    expect(_show(dropResult(_state(), _open, 3, 1)), 'G[x,a,b] y');
  });

  test('a member dropped among loose workspaces leaves the group', () {
    // a (1) to after x: list without a is H b x y; index 3 is before y.
    expect(_show(dropResult(_state(), _open, 1, 3)), 'G[b] x a y');
  });

  test(
    'right after the last member: a member stays, a loose one stays out',
    () {
      // a (1) to after b (end of group): H b | x y, index 2.
      expect(_show(dropResult(_state(), _open, 1, 2)), 'G[b,a] x y');
      // y (4) to just after b: H a b | x, index 3.
      expect(_show(dropResult(_state(), _open, 4, 3)), 'G[a,b] y x');
    },
  );

  test('a group header moves the group with its members', () {
    // Header (0) to the end.
    expect(_show(dropResult(_state(), _open, 0, 4)), 'x y G[a,b]');
    // Header to before y: list without header is a b x y; y is at 3.
    expect(_show(dropResult(_state(), _open, 0, 3)), 'x G[a,b] y');
  });

  test('ops: joining a group, then ordering', () {
    final s = _state();
    final want = dropResult(s, _open, 4, 2); // G[a,y,b] x
    expect(membershipOps(currentTop(s), want).map((o) => '$o').toList(), [
      'add(G, y)',
    ]);
    // After cmux adds y (say at the group's end), it is put after a.
    final added = [
      const TopGroup('G', 'g', ['a', 'b', 'y']),
      const TopLoose('x'),
    ];
    expect(orderOps(added, want).map((o) => '$o').toList(), [
      'reorder(y, before: null, after: a)',
    ]);
  });

  test('ops: a group moving past a loose workspace moves the loose one', () {
    final s = _state();
    final want = dropResult(s, _open, 0, 3); // x G[a,b] y
    expect(membershipOps(currentTop(s), want), isEmpty);
    expect(orderOps(currentTop(s), want).map((o) => '$o').toList(), [
      'reorder(x, before: g, after: null)',
    ]);
  });

  test('ops: nothing to do for the same order', () {
    final s = _state();
    expect(orderOps(currentTop(s), currentTop(s)), isEmpty);
  });

  test('ops: groups reorder among themselves', () {
    const now = [
      TopGroup('G', 'g', ['a']),
      TopLoose('x'),
      TopGroup('H', 'h', []),
    ];
    const want = [
      TopGroup('H', 'h', []),
      TopGroup('G', 'g', ['a']),
      TopLoose('x'),
    ];
    expect(orderOps(now, want).map((o) => '$o').toList(), [
      'moveGroup(H, before: G, after: null)',
    ]);
  });
}
