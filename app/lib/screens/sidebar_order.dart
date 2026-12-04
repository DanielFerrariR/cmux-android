// Drag-to-reorder for the sidebar: what a drop means, and the cmux calls
// that get the Mac's sidebar into that order.
//
// cmux's rules, found by trying them:
// - workspace.reorder (before/after a workspace) moves a workspace that is
//   not in a group anywhere, and a group member only within its group.
// - workspace.group.move (before/after a group) moves a whole group, but only
//   relative to other groups.
// - workspace.group.add / remove change membership; where the workspace lands
//   is up to cmux, so the order is fixed up after.

import '../app_state.dart';
import '../models/models.dart';

/// One top-level item of the sidebar: a group (its anchor workspace is the
/// header, [members] are the rest, in order) or a workspace in no group.
sealed class TopItem {
  const TopItem();
  String get firstWorkspace;
  String get lastWorkspace;
}

class TopGroup extends TopItem {
  const TopGroup(this.groupId, this.anchorId, this.members);
  final String groupId;
  final String anchorId;
  final List<String> members;
  @override
  String get firstWorkspace => anchorId;
  @override
  String get lastWorkspace => members.isEmpty ? anchorId : members.last;
}

class TopLoose extends TopItem {
  const TopLoose(this.workspaceId);
  final String workspaceId;
  @override
  String get firstWorkspace => workspaceId;
  @override
  String get lastWorkspace => workspaceId;
}

/// A row of the sidebar while reordering: a group header, or a workspace
/// ([group] set when it is a member shown under its header).
class SidebarRow {
  const SidebarRow.header(WorkspaceGroup this.header)
    : workspace = null,
      group = null;
  const SidebarRow.workspace(String this.workspace, {this.group})
    : header = null;
  final WorkspaceGroup? header;
  final String? workspace;
  final WorkspaceGroup? group;
  bool get isHeader => header != null;
}

/// The sidebar as it is now, top-level items in order.
List<TopItem> currentTop(CmuxState s) {
  final out = <TopItem>[];
  final seen = <String>{};
  for (final ws in s.workspaces) {
    final g = s.group(ws.groupId);
    if (g == null || g.anchorId == null) {
      out.add(TopLoose(ws.id));
      continue;
    }
    if (!seen.add(g.id)) continue;
    out.add(
      TopGroup(g.id, g.anchorId!, [
        for (final m in s.workspaces)
          if (m.groupId == g.id && m.id != g.anchorId) m.id,
      ]),
    );
  }
  return out;
}

/// The rows shown while reordering; members of collapsed groups are hidden.
List<SidebarRow> sidebarRows(
  CmuxState s,
  bool Function(WorkspaceGroup) collapsed,
) {
  final rows = <SidebarRow>[];
  for (final item in currentTop(s)) {
    switch (item) {
      case TopLoose(:final workspaceId):
        rows.add(SidebarRow.workspace(workspaceId));
      case TopGroup(:final groupId, :final members):
        final g = s.group(groupId)!;
        rows.add(SidebarRow.header(g));
        if (!collapsed(g)) {
          for (final m in members) {
            rows.add(SidebarRow.workspace(m, group: g));
          }
        }
    }
  }
  return rows;
}

/// The sidebar after dragging row [from] to [to] (an index in the list
/// without the dragged row, as ReorderableListView reports once adjusted).
///
/// A workspace dropped under a group's header or between two of its members
/// joins that group; dropped right after a group's last member it keeps the
/// group it had. A group's header moves the whole group, landing before the
/// top-level item it was dropped on (after it, if that item is a group it
/// was dropped inside of).
List<TopItem> dropResult(
  CmuxState s,
  bool Function(WorkspaceGroup) collapsed,
  int from,
  int to,
) {
  final rows = sidebarRows(s, collapsed);
  final top = currentTop(s);
  final moved = rows[from];
  final rest = [...rows]..removeAt(from);

  TopItem itemOf(SidebarRow r) => top.firstWhere(
    (t) => switch (t) {
      TopGroup(:final groupId) => groupId == (r.header?.id ?? r.group?.id),
      TopLoose(:final workspaceId) =>
        r.header == null && r.group == null && workspaceId == r.workspace,
    },
  );

  if (moved.isHeader) {
    final g = moved.header!;
    final mine = top.firstWhere((t) => t is TopGroup && t.groupId == g.id);
    // The group's own members move with it.
    var at = to;
    final others = <SidebarRow>[];
    for (var i = 0; i < rest.length; i++) {
      if (rest[i].group?.id == g.id) {
        if (i < to) at--;
        continue;
      }
      others.add(rest[i]);
    }
    final result = [...top]..remove(mine);
    if (at >= others.length) return result..add(mine);
    final next = others[at];
    final target = itemOf(next);
    var i = result.indexOf(target);
    // Dropped among another group's members: after that group.
    if (!next.isHeader && next.group != null) i++;
    return result..insert(i, mine);
  }

  final ws = moved.workspace!;
  final prev = to > 0 ? rest[to - 1] : null;
  final next = to < rest.length ? rest[to] : null;
  WorkspaceGroup? join;
  if (next != null && !next.isHeader && next.group != null) {
    join = next.group; // before one of its members
  } else if (prev != null && prev.isHeader && !collapsed(prev.header!)) {
    join = prev.header; // right under its header
  } else if (prev != null && !prev.isHeader && prev.group != null) {
    // Just after a group's last member: keep the group it had.
    join = moved.group?.id == prev.group!.id ? prev.group : null;
  }

  // Rebuild the top-level list from the rows, with [ws] at its new place.
  final placed = [...rest]..insert(to, moved);
  final out = <TopItem>[];
  for (final r in placed) {
    if (r.isHeader) {
      final g = r.header!;
      final cur =
          top.firstWhere((t) => t is TopGroup && t.groupId == g.id) as TopGroup;
      // Collapsed: its members aren't rows, keep them as they are.
      out.add(
        TopGroup(
          g.id,
          cur.anchorId,
          collapsed(g) ? [...cur.members.where((m) => m != ws)] : [],
        ),
      );
      continue;
    }
    final id = r.workspace!;
    final inGroup = identical(r, moved) ? join : r.group;
    if (inGroup == null) {
      out.add(TopLoose(id));
    } else {
      final g = out.lastWhere(
        (t) => t is TopGroup && t.groupId == inGroup.id,
      ) as TopGroup;
      g.members.add(id);
    }
  }
  return out;
}

/// A call to make on the Mac.
sealed class OrderOp {
  const OrderOp();
}

class RemoveFromGroup extends OrderOp {
  const RemoveFromGroup(this.workspaceId);
  final String workspaceId;
  @override
  String toString() => 'remove($workspaceId)';
}

class AddToGroup extends OrderOp {
  const AddToGroup(this.groupId, this.workspaceId);
  final String groupId;
  final String workspaceId;
  @override
  String toString() => 'add($groupId, $workspaceId)';
}

class MoveGroup extends OrderOp {
  const MoveGroup(this.groupId, {this.before, this.after});
  final String groupId;
  final String? before;
  final String? after;
  @override
  String toString() => 'moveGroup($groupId, before: $before, after: $after)';
}

class ReorderWorkspace extends OrderOp {
  const ReorderWorkspace(this.workspaceId, {this.before, this.after});
  final String workspaceId;
  final String? before;
  final String? after;
  @override
  String toString() => 'reorder($workspaceId, before: $before, after: $after)';
}

/// Step 1: membership changes.
List<OrderOp> membershipOps(List<TopItem> now, List<TopItem> want) {
  final groupOf = <String, String?>{};
  for (final t in now) {
    switch (t) {
      case TopLoose(:final workspaceId):
        groupOf[workspaceId] = null;
      case TopGroup(:final groupId, :final anchorId, :final members):
        groupOf[anchorId] = groupId;
        for (final m in members) {
          groupOf[m] = groupId;
        }
    }
  }
  final ops = <OrderOp>[];
  for (final t in want) {
    switch (t) {
      case TopLoose(:final workspaceId):
        if (groupOf[workspaceId] != null) ops.add(RemoveFromGroup(workspaceId));
      case TopGroup(:final groupId, :final members):
        for (final m in members) {
          final had = groupOf[m];
          if (had == groupId) continue;
          if (had != null) ops.add(RemoveFromGroup(m));
          ops.add(AddToGroup(groupId, m));
        }
    }
  }
  return ops;
}

/// Step 2, once membership matches: groups among themselves, members within
/// their group, then workspaces in no group around them. Simulated on a copy,
/// so each call is planned against the order the previous ones leave.
List<OrderOp> orderOps(List<TopItem> now, List<TopItem> want) {
  final sim = [
    for (final t in now)
      switch (t) {
        TopGroup() => TopGroup(t.groupId, t.anchorId, [...t.members]),
        TopLoose() => t,
      },
  ];
  final ops = <OrderOp>[];
  TopGroup simGroup(String id) =>
      sim.firstWhere((t) => t is TopGroup && t.groupId == id) as TopGroup;

  // Groups, relative to each other.
  final wantGroups = [
    for (final t in want)
      if (t is TopGroup) t.groupId,
  ];
  for (var i = 0; i < wantGroups.length; i++) {
    final simGroups = [
      for (final t in sim)
        if (t is TopGroup) t.groupId,
    ];
    if (simGroups.indexOf(wantGroups[i]) == i) continue;
    final g = simGroup(wantGroups[i]);
    sim.remove(g);
    if (i == 0) {
      final first = simGroup(simGroups.firstWhere((x) => x != g.groupId));
      ops.add(MoveGroup(g.groupId, before: first.groupId));
      sim.insert(sim.indexOf(first), g);
    } else {
      final prev = simGroup(wantGroups[i - 1]);
      ops.add(MoveGroup(g.groupId, after: prev.groupId));
      sim.insert(sim.indexOf(prev) + 1, g);
    }
  }

  // Members, within their group.
  for (final t in want) {
    if (t is! TopGroup) continue;
    final g = simGroup(t.groupId);
    var prev = g.anchorId;
    for (var i = 0; i < t.members.length; i++) {
      final m = t.members[i];
      if (i < g.members.length && g.members[i] == m) {
        prev = m;
        continue;
      }
      ops.add(ReorderWorkspace(m, after: prev));
      g.members.remove(m);
      g.members.insert(i, m);
      prev = m;
    }
  }

  // Workspaces in no group, from the last one up, each placed before what
  // should follow it (already in place) or after what should precede it.
  for (var i = want.length - 1; i >= 0; i--) {
    final t = want[i];
    if (t is! TopLoose) continue;
    final cur = sim.indexWhere(
      (x) => x is TopLoose && x.workspaceId == t.workspaceId,
    );
    final item = sim[cur];
    if (i + 1 < want.length) {
      final nextFirst = want[i + 1].firstWorkspace;
      final at = sim.indexWhere((x) => x.firstWorkspace == nextFirst);
      if (at == cur + 1) continue;
      ops.add(ReorderWorkspace(t.workspaceId, before: nextFirst));
      sim.removeAt(cur);
      sim.insert(sim.indexWhere((x) => x.firstWorkspace == nextFirst), item);
    } else if (i > 0) {
      if (cur == sim.length - 1) continue;
      final prevLast = want[i - 1].lastWorkspace;
      ops.add(ReorderWorkspace(t.workspaceId, after: prevLast));
      sim.removeAt(cur);
      sim.add(item);
    }
  }
  return ops;
}

/// Gets the Mac's sidebar into the order [want]: membership first, then the
/// order, re-reading the state in between since cmux decides where a
/// workspace lands when it joins or leaves a group.
Future<void> applyOrder(AppState app, List<TopItem> want) async {
  Future<void> run(OrderOp op) => switch (op) {
    RemoveFromGroup(:final workspaceId) => app.client.removeFromGroup(
      workspaceId,
    ),
    AddToGroup(:final groupId, :final workspaceId) => app.client.addToGroup(
      groupId,
      workspaceId,
    ),
    MoveGroup(:final groupId, :final before, :final after) =>
      app.client.moveGroup(groupId, before: before, after: after),
    ReorderWorkspace(:final workspaceId, :final before, :final after) =>
      app.client.reorderWorkspace(workspaceId, before: before, after: after),
  };
  final s = app.state;
  if (s == null) return;
  final members = membershipOps(currentTop(s), want);
  for (final op in members) {
    await run(op);
  }
  if (members.isNotEmpty) await app.refresh(force: true);
  for (final op in orderOps(currentTop(app.state!), want)) {
    await run(op);
  }
  await app.refresh(force: true);
}
