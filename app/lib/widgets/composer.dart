import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

// -----------------------------------------------------------------------------
// Attachments
// -----------------------------------------------------------------------------

enum AttachmentStatus { uploading, ready, failed }

/// A photo or file from the phone, shown in the message as a token like
/// `[Image 1: shot.jpg]` and sent as its path on the Mac.
class Attachment {
  Attachment({required this.number, required this.name, required this.image})
    : token =
          '[${image ? 'Image' : 'File'} $number: '
          '${name.replaceAll(RegExp(r'[\[\]\n]'), '')}]';

  final int number;
  final String name;
  final bool image;
  final String token;
  AttachmentStatus status = AttachmentStatus.uploading;
  String? path; // on the Mac, once uploaded
  bool sent = false;
}

/// The compose box's text, with attachment tokens drawn as chips.
class ComposerController extends TextEditingController {
  final List<Attachment> attachments = [];

  /// Redraws the tokens after an attachment's status changed.
  void refresh() => notifyListeners();

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (attachments.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final t = CmuxTheme.of(context);
    final spans = <TextSpan>[];
    var i = 0;
    for (final r in tokenRanges(text, attachments.map((a) => a.token))) {
      final a = attachments.firstWhere((a) => a.token == r.token);
      if (r.start > i) spans.add(TextSpan(text: text.substring(i, r.start)));
      final color = switch (a.status) {
        AttachmentStatus.uploading => t.muted,
        AttachmentStatus.ready => t.accent,
        AttachmentStatus.failed => t.danger,
      };
      spans.add(
        TextSpan(
          text: a.token,
          style: TextStyle(
            color: color,
            backgroundColor: color.withValues(alpha: 0.14),
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      i = r.end;
    }
    if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
    return TextSpan(style: style, children: spans);
  }
}

/// Where each token occurs in [text], in order.
List<({int start, int end, String token})> tokenRanges(
  String text,
  Iterable<String> tokens,
) {
  final out = <({int start, int end, String token})>[];
  for (final t in tokens) {
    for (var i = text.indexOf(t); i >= 0; i = text.indexOf(t, i + t.length)) {
      out.add((start: i, end: i + t.length, token: t));
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Keeps attachment tokens whole: an edit that touches one removes all of
/// it, and typing inside one goes after it.
class TokenGuard extends TextInputFormatter {
  TokenGuard(this.tokens);

  final Iterable<String> Function() tokens;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final toks = tokens().toList();
    final o = oldValue.text, n = newValue.text;
    if (toks.isEmpty || o == n) return newValue;
    final edited = guardTokens(o, n, toks);
    if (edited == null) return newValue;
    return TextEditingValue(
      text: edited.text,
      selection: TextSelection.collapsed(offset: edited.caret),
    );
  }
}

/// The edit from [o] to [n] widened to whole tokens, or null if it leaves
/// every token alone or whole.
({String text, int caret})? guardTokens(
  String o,
  String n,
  List<String> tokens,
) {
  var p = 0;
  final maxP = math.min(o.length, n.length);
  while (p < maxP && o.codeUnitAt(p) == n.codeUnitAt(p)) {
    p++;
  }
  var s = 0;
  while (s < o.length - p &&
      s < n.length - p &&
      o.codeUnitAt(o.length - 1 - s) == n.codeUnitAt(n.length - 1 - s)) {
    s++;
  }
  var start = p, end = o.length - s;
  final inserted = n.substring(p, n.length - s);
  var changed = false;
  final ranges = tokenRanges(o, tokens);
  if (end == start) {
    // Typing inside a token moves the text after it.
    for (final r in ranges) {
      if (start > r.start && start < r.end) {
        start = end = r.end;
        changed = true;
      }
    }
  } else {
    var grew = true;
    while (grew) {
      grew = false;
      for (final r in ranges) {
        if (r.start < end &&
            r.end > start &&
            (r.start < start || r.end > end)) {
          start = math.min(start, r.start);
          end = math.max(end, r.end);
          grew = changed = true;
        }
      }
    }
  }
  if (!changed) return null;
  return (
    text: o.substring(0, start) + inserted + o.substring(end),
    caret: start + inserted.length,
  );
}

/// [text] with each ready attachment's token replaced by its path.
String withPaths(String text, List<Attachment> attachments) {
  for (final a in attachments) {
    if (a.path != null) text = text.replaceAll(a.token, a.path!);
  }
  return text;
}

// -----------------------------------------------------------------------------
// "/" and "@" pickers
// -----------------------------------------------------------------------------

class SlashCommand {
  const SlashCommand(this.name, [this.description = '', this.source = '']);

  factory SlashCommand.fromJson(Map<Object?, Object?> j) => SlashCommand(
    j['name'] as String,
    (j['description'] as String?) ?? '',
    (j['source'] as String?) ?? '',
  );

  final String name; // without the "/"
  final String description;
  final String source; // Project, Personal, a plugin, or Claude Code
}

enum PickerKind { commands, files }

/// What the cursor is completing: "/…" at the start of the message, or
/// "@…" at the start of a word.
({PickerKind kind, int start, String query})? pickerTrigger(
  String text,
  int cursor,
) {
  if (cursor < 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final slash = RegExp(r'^/(\S*)$').firstMatch(before);
  if (slash != null) {
    return (kind: PickerKind.commands, start: 0, query: slash.group(1)!);
  }
  final at = RegExp(r'(?:^|\s)@(\S*)$').firstMatch(before);
  if (at != null) {
    final start = before.length - at.group(1)!.length - 1;
    return (kind: PickerKind.files, start: start, query: at.group(1)!);
  }
  return null;
}

const _maxShown = 50;

List<SlashCommand> rankCommands(List<SlashCommand> all, String query) {
  final q = query.toLowerCase();
  if (q.isEmpty) return all.take(_maxShown).toList();
  int? score(SlashCommand c) {
    final n = c.name.toLowerCase();
    if (n.startsWith(q)) return 0;
    if (n.split(RegExp(r'[:-]')).any((w) => w.startsWith(q))) return 1;
    if (n.contains(q)) return 2;
    if (c.description.toLowerCase().contains(q)) return 3;
    return null;
  }

  final hits =
      [
        for (final c in all)
          if (score(c) case final s?) (c, s),
      ]..sort(
        (a, b) => a.$2 != b.$2 ? a.$2 - b.$2 : a.$1.name.compareTo(b.$1.name),
      );
  return hits.take(_maxShown).map((h) => h.$1).toList();
}

bool _subsequence(String q, String s) {
  var i = 0;
  for (var j = 0; j < s.length && i < q.length; j++) {
    if (s.codeUnitAt(j) == q.codeUnitAt(i)) i++;
  }
  return i == q.length;
}

/// Project paths matching [query]; folders end in "/".
List<String> rankFiles(List<String> all, String query) {
  final q = query.toLowerCase();
  if (q.isEmpty) {
    // The top level first, like a file browser.
    bool top(String f) {
      final i = f.indexOf('/');
      return i < 0 || i == f.length - 1;
    }

    final tops = all.where(top).toList()
      ..sort((a, b) {
        final da = a.endsWith('/'), db = b.endsWith('/');
        return da != db ? (da ? -1 : 1) : a.compareTo(b);
      });
    return tops.take(_maxShown).toList();
  }
  int? score(String f) {
    final lower = f.toLowerCase();
    final trimmed = lower.endsWith('/')
        ? lower.substring(0, lower.length - 1)
        : lower;
    final base = trimmed.substring(trimmed.lastIndexOf('/') + 1);
    if (lower.startsWith(q)) return 0;
    if (base.startsWith(q)) return 1;
    if (base.contains(q)) return 2;
    if (lower.contains(q)) return 3;
    if (_subsequence(q, lower)) return 4;
    return null;
  }

  final hits = [
    for (final f in all)
      if (score(f) case final s?) (f, s),
  ]..sort((a, b) => a.$2 != b.$2 ? a.$2 - b.$2 : a.$1.length - b.$1.length);
  return hits.take(_maxShown).map((h) => h.$1).toList();
}

/// The list above the compose box while typing "/…" or "@…".
class PickerPanel extends StatelessWidget {
  const PickerPanel({
    super.key,
    required this.kind,
    required this.commands,
    required this.files,
    required this.loading,
    required this.error,
    required this.onCommand,
    required this.onFile,
  });

  final PickerKind kind;
  final List<SlashCommand> commands;
  final List<String> files;
  final bool loading;
  final String? error;
  final ValueChanged<SlashCommand> onCommand;
  final ValueChanged<String> onFile;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final mono = TextStyle(
      fontFamily: kMonoFont,
      fontFamilyFallback: kMonoFallback,
      fontSize: 13,
      color: t.fg,
    );
    final count = kind == PickerKind.commands ? commands.length : files.length;
    Widget body;
    if (count == 0) {
      body = Padding(
        padding: const EdgeInsets.all(12),
        child: loading
            ? Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: t.accent,
                  ),
                ),
              )
            : Text(
                error ??
                    (kind == PickerKind.commands
                        ? 'No matching commands'
                        : 'No matching files'),
                style: TextStyle(color: t.muted, fontSize: 12),
              ),
      );
    } else {
      body = ListView.builder(
        padding: EdgeInsets.zero,
        shrinkWrap: true,
        reverse: true, // the best match sits next to the text field
        itemCount: count,
        itemBuilder: (context, i) {
          if (kind == PickerKind.commands) {
            final c = commands[i];
            return InkWell(
              onTap: () => onCommand(c),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '/${c.name}',
                            style: mono.copyWith(color: t.accent),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (c.source.isNotEmpty)
                          Text(
                            c.source,
                            style: TextStyle(color: t.muted, fontSize: 11),
                          ),
                      ],
                    ),
                    if (c.description.isNotEmpty)
                      Text(
                        c.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: t.muted, fontSize: 12),
                      ),
                  ],
                ),
              ),
            );
          }
          final f = files[i];
          final dir = f.endsWith('/');
          final trimmed = dir ? f.substring(0, f.length - 1) : f;
          final cut = trimmed.lastIndexOf('/') + 1;
          return InkWell(
            onTap: () => onFile(f),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    dir ? Icons.folder_outlined : Icons.description_outlined,
                    size: 16,
                    color: t.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: f.substring(0, cut),
                            style: mono.copyWith(color: t.muted),
                          ),
                          TextSpan(text: f.substring(cut)),
                        ],
                      ),
                      style: mono,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: t.surfaceHigh,
        border: Border(top: BorderSide(color: t.divider)),
      ),
      child: body,
    );
  }
}
