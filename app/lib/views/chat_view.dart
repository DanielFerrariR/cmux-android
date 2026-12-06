// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';

/// A Claude Code conversation rendered natively for the phone's width, from
/// the session transcript, so the Mac terminal keeps its own size.
///
/// At the bottom it follows new messages. Scrolled up, it holds still while
/// you read: new messages go below, out of view, and a button jumps to them.
class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.messages, this.fontSize = 13});

  final List<TranscriptMessage> messages;
  final double fontSize;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _scroll = ScrollController();
  final _centerKey = UniqueKey();

  /// Messages before this index sit in the list anchored at the bottom; the
  /// ones after it arrived while you were reading, and go below them. Null
  /// while following the bottom.
  int? _pivot;
  double? _height;

  bool get _following => _pivot == null;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final p = _scroll.position;
    final atBottom = p.pixels <= p.minScrollExtent + 24;
    if (_following && !atBottom) {
      setState(() => _pivot = widget.messages.length);
    } else if (!_following && atBottom && !p.isScrollingNotifier.value) {
      // Back at the bottom: everything joins the anchored list again. Shift
      // the offset by what was below, so nothing moves on screen.
      p.correctPixels(p.pixels - p.minScrollExtent);
      setState(() => _pivot = null);
    }
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    // Already there (the button can outlive a scroll that ended at the
    // bottom): just follow again.
    if (p.pixels <= p.minScrollExtent + 24) {
      _scroll.jumpTo(p.minScrollExtent);
      _onScroll();
      return;
    }
    _scroll
        .animateTo(
          p.minScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        )
        .then((_) {
          if (mounted && _scroll.hasClients) _onScroll();
        });
  }

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final sheet = chatMarkdownSheet(context, t, widget.fontSize);
    final messages = widget.messages;
    // The transcript can also shrink (compaction, a new session).
    if (_pivot != null && _pivot! > messages.length) _pivot = messages.length;
    final pivot = _pivot ?? messages.length;
    final newer = messages.length - pivot;

    Widget item(int index) => Padding(
      key: ValueKey(index),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: _message(context, t, sheet, messages[index]),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // The live area under the chat grows and shrinks; anchored at the
        // bottom, that would move what you're reading. Make up for it.
        final h = constraints.maxHeight;
        final old = _height;
        _height = h;
        if (old != null && old != h && !_following) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scroll.hasClients) {
              final p = _scroll.position;
              p.correctPixels(p.pixels + (old - h));
              p.notifyListeners();
            }
          });
        }
        return Stack(
          children: [
            // Re-anchoring waits for a fling to end, so check again then.
            NotificationListener<ScrollEndNotification>(
              onNotification: (_) {
                Future.delayed(Duration.zero, () {
                  if (mounted && _scroll.hasClients) _onScroll();
                });
                return false;
              },
              child: CustomScrollView(
                controller: _scroll,
                reverse: true, // newest at the bottom, like the terminal
                center: _centerKey,
                slivers: [
                  // Below the anchor: messages that came in while reading.
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => item(pivot + i),
                        childCount: newer,
                      ),
                    ),
                  ),
                  SliverPadding(
                    key: _centerKey,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => item(pivot - 1 - i),
                        childCount: pivot,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!_following)
              Positioned(
                right: 12,
                bottom: 12,
                child: Material(
                  color: t.surfaceHigh,
                  shape: StadiumBorder(side: BorderSide(color: t.divider)),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: _jumpToBottom,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.arrow_downward, size: 16, color: t.fg),
                          if (newer > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              newer == 1 ? '1 new' : '$newer new',
                              style: TextStyle(color: t.fg, fontSize: 12),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _message(
    BuildContext context,
    ThemeController t,
    MarkdownStyleSheet sheet,
    TranscriptMessage m,
  ) {
    final mono = TextStyle(
      fontFamily: kMonoFont,
      fontFamilyFallback: kMonoFallback,
      fontSize: widget.fontSize,
      height: 1.4,
    );
    switch (m.role) {
      case 'user':
        final images = {
          for (final x in _uploadedImage.allMatches(m.text)) x.group(0)!,
        };
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: t.surfaceHigh,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '❯ ',
                      style: mono.copyWith(color: t.muted),
                    ),
                    TextSpan(
                      text: m.text,
                      style: mono.copyWith(color: t.termFg),
                    ),
                  ],
                ),
              ),
              if (images.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final path in images) _UploadThumb(path: path),
                  ],
                ),
              ],
            ],
          ),
        );
      case 'assistant':
        return MarkdownBody(
          data: stackTables(m.text),
          selectable: true,
          styleSheet: sheet,
          onTapLink: (text, href, title) {
            if (href != null &&
                (href.startsWith('http://') || href.startsWith('https://'))) {
              launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication);
            }
          },
        );
      case 'tool':
        return _ToolLine(message: m, style: mono, theme: t);
      default:
        return Row(
          children: [
            Expanded(child: Divider(color: t.divider)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                m.text,
                style: mono.copyWith(
                  color: t.muted,
                  fontSize: widget.fontSize - 2,
                ),
              ),
            ),
            Expanded(child: Divider(color: t.divider)),
          ],
        );
    }
  }
}

/// "● Bash  npm test": one line, tap to see the whole summary.
class _ToolLine extends StatefulWidget {
  const _ToolLine({
    required this.message,
    required this.style,
    required this.theme,
  });

  final TranscriptMessage message;
  final TextStyle style;
  final ThemeController theme;

  @override
  State<_ToolLine> createState() => _ToolLineState();
}

class _ToolLineState extends State<_ToolLine> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final m = widget.message;
    final small = widget.style.copyWith(
      fontSize: (widget.style.fontSize ?? 13) - 1,
    );
    return InkWell(
      onTap: () => setState(() => _open = !_open),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '● ',
              style: small.copyWith(color: m.error ? t.red : t.green),
            ),
            TextSpan(
              text: m.name,
              style: small.copyWith(
                color: t.termFg,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (m.summary.isNotEmpty)
              TextSpan(
                text: '  ${m.summary}',
                style: small.copyWith(color: t.muted),
              ),
          ],
        ),
        maxLines: _open ? null : 1,
        overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
      ),
    );
  }
}

MarkdownStyleSheet chatMarkdownSheet(
  BuildContext context,
  ThemeController t,
  double fontSize,
) {
  final body = TextStyle(
    fontFamily: kMonoFont,
    fontFamilyFallback: kMonoFallback,
    fontSize: fontSize,
    height: 1.4,
    color: t.termFg,
  );
  final bold = body.copyWith(fontWeight: FontWeight.bold);
  return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
    p: body,
    listBullet: body.copyWith(color: t.muted),
    strong: const TextStyle(fontWeight: FontWeight.bold),
    em: const TextStyle(fontStyle: FontStyle.italic),
    h1: bold.copyWith(fontSize: fontSize + 3),
    h2: bold.copyWith(fontSize: fontSize + 2),
    h3: bold.copyWith(fontSize: fontSize + 1),
    h4: bold,
    h5: bold,
    h6: bold,
    a: body.copyWith(color: t.claudeCode, decoration: TextDecoration.underline),
    code: body.copyWith(
      color: t.claudeCode,
      backgroundColor: Colors.transparent,
    ),
    codeblockPadding: const EdgeInsets.all(8),
    codeblockDecoration: BoxDecoration(
      color: t.surface,
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: t.divider),
    ),
    blockquote: body.copyWith(color: t.muted),
    blockquoteDecoration: BoxDecoration(
      border: Border(left: BorderSide(color: t.divider, width: 3)),
    ),
    blockquotePadding: const EdgeInsets.only(left: 10),
    tableBody: body,
    tableHead: bold,
    tableBorder: TableBorder.all(color: t.divider),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: t.termFg.withValues(alpha: 0.5))),
    ),
    pPadding: EdgeInsets.zero,
    blockSpacing: fontSize * 0.8,
  );
}

/// Rewrites markdown tables as stacked "**Header:** value" blocks separated by
/// rules, which is how Claude Code lays tables out on a narrow terminal.
String stackTables(String md) {
  final lines = md.split('\n');
  final out = <String>[];
  var inFence = false;
  bool isRow(String l) => l.trimLeft().startsWith('|');
  bool isSep(String l) =>
      RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$').hasMatch(l);
  List<String> cells(String l) {
    var s = l.trim();
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|')) s = s.substring(0, s.length - 1);
    return s.split('|').map((c) => c.trim()).toList();
  }

  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.trimLeft().startsWith('```')) inFence = !inFence;
    if (!inFence && isRow(l) && i + 1 < lines.length && isSep(lines[i + 1])) {
      final head = cells(l);
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length && isRow(lines[i])) {
        rows.add(cells(lines[i]));
        i++;
      }
      i--;
      for (var r = 0; r < rows.length; r++) {
        if (r > 0) out.add('\n---\n');
        for (var c = 0; c < head.length; c++) {
          final v = c < rows[r].length ? rows[r][c] : '';
          final h = head[c].isEmpty ? '' : '**${head[c]}:** ';
          out.add('$h$v  ');
        }
      }
      out.add('');
      continue;
    }
    out.add(l);
  }
  return out.join('\n');
}

/// A photo sent from the phone: the bridge keeps them in this folder.
final _uploadedImage = RegExp(
  r'/\S*/\.local/share/shannon/uploads/\S+?\.(?:png|jpe?g|gif|webp)',
  caseSensitive: false,
);

class _UploadThumb extends StatelessWidget {
  const _UploadThumb({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final client = AppStateScope.of(context).client;
    final t = CmuxTheme.of(context);
    Widget image(BoxFit fit) => Image.network(
      client.uploadUrl(path).toString(),
      headers: client.authHeaders,
      fit: fit,
      errorBuilder: (_, _, _) => Container(
        color: t.surface,
        alignment: Alignment.center,
        child: Icon(Icons.broken_image_outlined, color: t.muted, size: 20),
      ),
    );
    return GestureDetector(
      onTap: () => showDialog<void>(
        context: context,
        builder: (c) => Dialog(
          insetPadding: const EdgeInsets.all(12),
          backgroundColor: Colors.black,
          child: GestureDetector(
            onTap: () => Navigator.pop(c),
            child: InteractiveViewer(child: image(BoxFit.contain)),
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(width: 96, height: 96, child: image(BoxFit.cover)),
      ),
    );
  }
}
