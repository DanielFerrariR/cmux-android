import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../api/bridge_client.dart';
import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../widgets/input_bar.dart';
import 'chat_view.dart';
import 'rewrap.dart';

/// One terminal tab, laid out for the phone without resizing the Mac terminal:
/// a native chat view when a Claude Code session runs in it (from its
/// transcript), otherwise the live terminal re-wrapped to the phone's width.
/// Only when the user turns on "Resize to phone" does the tab hold a
/// phone-sized viewport on the Mac terminal (for vim, htop, menus).
class TerminalTab extends StatefulWidget {
  const TerminalTab({
    super.key,
    required this.surface,
    required this.workspaceId,
    required this.active,
  });

  final SurfaceInfo surface;
  final String workspaceId;
  final bool active;

  @override
  State<TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends State<TerminalTab>
    with SingleTickerProviderStateMixin {
  /// cmux's pane flash: two quick blinks of a ring around the terminal.
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final Animation<double> _flashOpacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 2),
  ]).animate(_flash);
  StreamSubscription<String>? _flashSub;

  /// The spinner/"done" rows from the last screen where the Mac wasn't
  /// scrolled up.
  List<List<TerminalRun>> _lastNotes = const [];
  Offset? _downAt;
  DateTime? _downTime;

  RenderGrid? _grid;
  String _gridSig = '';
  String? _error;
  Timer? _timer;
  bool _inflight = false;
  double _fontSize = 12;
  double _baseFontSize = 12;
  Map<String, dynamic>? _inputState;
  int _inputStateTick = 0;
  List<TranscriptMessage>? _messages;
  String? _transcriptVersion;
  bool _hasTranscript = false;

  /// Whether we know yet if this terminal has a conversation to show. Until we
  /// do, an agent tab shows a spinner rather than flashing the raw terminal.
  bool _transcriptKnown = false;

  late AppState _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppStateScope.read(context);
  }

  @override
  void initState() {
    super.initState();
    final cached = AppStateScope.read(context).transcripts[widget.surface.id];
    if (cached != null) {
      _transcriptKnown = true;
      _hasTranscript = cached.available;
      _messages = cached.messages;
      _transcriptVersion = cached.version;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncActive());
    _flashSub = AppStateScope.read(context).flashes.listen((id) {
      if (id == widget.surface.id && mounted) _flash.forward(from: 0);
    });
  }

  @override
  void didUpdateWidget(covariant TerminalTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.surface.id != widget.surface.id) {
      _syncActive();
    }
  }

  void _syncActive() {
    if (!mounted) return;
    if (widget.active) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _tick(),
      );
      _tick();
      _refreshTranscript();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _tick() async {
    if (_inflight || !mounted || !widget.active || !_app.isForeground) return;
    _inflight = true;
    try {
      // Read-only: the Mac terminal keeps its size; the phone re-wraps.
      final result = await _app.client.replay(widget.surface.id);
      if (!mounted || !widget.active || _disposed) return;
      final grid = RenderGrid.fromReplay(result);
      if (grid != null) {
        if (grid.theme != null) _app.theme.update(grid.theme!);
        final sig = grid.signature;
        if (sig != _gridSig || _error != null) {
          setState(() {
            _grid = grid;
            _gridSig = sig;
            _error = null;
          });
        }
      }
      // Agent prompt state and the transcript change slower.
      if (++_inputStateTick % 3 == 0) {
        _refreshInputState();
        _refreshTranscript();
      }
    } on BridgeException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      _inflight = false;
    }
  }

  Future<void> _refreshTranscript() async {
    try {
      final r = await _app.client.transcript(
        widget.surface.id,
        since: _transcriptVersion,
      );
      if (!mounted) return;
      if (r['available'] != true) {
        _app.transcripts[widget.surface.id] = (
          available: false,
          messages: const [],
          version: null,
        );
        if (_hasTranscript || !_transcriptKnown) {
          setState(() {
            _hasTranscript = false;
            _transcriptKnown = true;
          });
        }
        return;
      }
      if (r['unchanged'] == true && _messages != null) {
        if (!_transcriptKnown) setState(() => _transcriptKnown = true);
        return;
      }
      final list = (r['messages'] as List? ?? const [])
          .map((m) => TranscriptMessage.fromJson((m as Map).cast()))
          .toList();
      final version = r['version'] as String?;
      _app.transcripts[widget.surface.id] = (
        available: true,
        messages: list,
        version: version,
      );
      setState(() {
        _hasTranscript = true;
        _transcriptKnown = true;
        _messages = list;
        _transcriptVersion = version;
      });
    } catch (_) {
      // Keep the last conversation; the terminal view still works.
      if (!_transcriptKnown && mounted) {
        setState(() => _transcriptKnown = true);
      }
    }
  }

  bool get _awaitingHuman {
    final s = _inputState;
    if (s == null) return false;
    return s['state'] == 'dialog' || s['waiting_on_human'] == true;
  }

  Future<void> _refreshInputState() async {
    try {
      final s = await _app.client.inputState(widget.surface.id);
      if (mounted) setState(() => _inputState = s);
    } catch (_) {}
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _flashSub?.cancel();
    _flash.dispose();
    super.dispose();
  }

  // Cell metrics for the mono font --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    final app = AppStateScope.of(context);
    final agent = app.selectedWorkspace?.agentFor(widget.surface.id);
    final bg = _grid?.background ?? theme.bg;
    final showChat = _hasTranscript && _messages != null;
    // An agent tab whose conversation we haven't checked yet: wait for it
    // instead of showing the raw terminal for a moment.
    final waitForChat = agent != null && !_transcriptKnown;

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              // Like clicking a pane in cmux: a tap clears its unread ring.
              // A Listener, so scrolling and pinching still work; only a
              // short touch that barely moved counts as a tap.
              Positioned.fill(
                child: Listener(
                  onPointerDown: (e) {
                    _downAt = e.position;
                    _downTime = DateTime.now();
                  },
                  onPointerUp: (e) {
                    final at = _downAt;
                    final t0 = _downTime;
                    if (at == null || t0 == null) return;
                    if ((e.position - at).distance < 12 &&
                        DateTime.now().difference(t0) <
                            const Duration(milliseconds: 400)) {
                      app.dismissUnread(widget.surface.id);
                    }
                  },
                  child: _content(theme, bg, showChat, waitForChat),
                ),
              ),
              // cmux's unread pane ring, and the flash on top of it.
              Positioned.fill(child: IgnorePointer(child: _ring(theme, app))),
            ],
          ),
        ),
        if (_error != null)
          Container(
            width: double.infinity,
            color: theme.danger.withValues(alpha: 0.15),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              _error!,
              style: TextStyle(color: theme.danger, fontSize: 12),
            ),
          ),
        InputBar(
          surfaceId: widget.surface.id,
          agent: agent,
          inputState: _inputState,
          onSent: () {
            Future.delayed(const Duration(milliseconds: 120), _tick);
          },
        ),
      ],
    );
  }

  Widget _content(
    ThemeController theme,
    Color bg,
    bool showChat,
    bool waitForChat,
  ) => Container(
    color: bg,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth - 8, constraints.maxHeight - 4);
        if (showChat) return _buildChat(theme, size);
        if (waitForChat) {
          return Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.muted,
              ),
            ),
          );
        }
        return GestureDetector(
          // Pinch to change the font size; rows re-wrap to the new
          // column count (or the terminal is resized, if asked).
          onScaleStart: (_) => _baseFontSize = _fontSize,
          onScaleUpdate: (d) {
            final f = (_baseFontSize * d.scale).clamp(7.0, 22.0);
            if ((f - _fontSize).abs() > 0.4) {
              setState(() => _fontSize = (f * 2).round() / 2);
            }
          },
          child: _buildGrid(theme, size),
        );
      },
    ),
  );

  Widget _ring(ThemeController theme, AppState app) {
    final unread = (app.state?.unreadForSurface(widget.surface.id) ?? 0) > 0;
    return AnimatedBuilder(
      animation: _flashOpacity,
      builder: (context, _) {
        final f = _flashOpacity.value;
        if (!unread && f == 0) return const SizedBox.shrink();
        return Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: unread
                  ? Color.lerp(theme.flash, theme.fg, f)!
                  : theme.flash.withValues(alpha: f),
              width: unread ? 2 + f : 3,
            ),
          ),
        );
      },
    );
  }

  /// Columns that fit the phone at the current font size.
  int _phoneCols(Size size) =>
      max(20, (size.width / measureCell(_fontSize).width).floor());

  Widget _buildChat(ThemeController theme, Size size) {
    final grid = _grid;
    return Column(
      children: [
        Expanded(child: ChatView(messages: _messages!)),
        if (grid != null) _liveArea(theme, grid, size),
      ],
    );
  }

  /// The live part of the Claude screen under the conversation: the spinner
  /// or "done" line, the ❯ input box with any draft, and the status lines.
  /// When Claude asks something (permission prompt, menu), the bottom of the
  /// screen instead, with an attention border.
  Widget _liveArea(ThemeController theme, RenderGrid grid, Size size) {
    final screenOnly = RenderGrid(
      columns: grid.columns,
      rows: grid.rows,
      spans: grid.spans,
      styles: grid.styles,
      cursor: grid.cursor,
      theme: grid.theme,
      foreground: grid.foreground,
      background: grid.background,
      scrollbackSpans: const [],
      scrollbackRows: 0,
      renderRevision: grid.renderRevision,
      activeScreen: grid.activeScreen,
    );
    final screen = gridRunRows(screenOnly, theme.terminal, _fontSize);
    final asking = _awaitingHuman;
    List<List<TerminalRun>> block;
    if (asking) {
      block = screen;
    } else {
      // When the Mac is scrolled up, the spinner/"done" line isn't on its
      // screen: keep showing the last one seen at the bottom.
      final parts = claudeLiveParts(screen);
      if (!parts.macScrolled) _lastNotes = parts.notes;
      block = [
        ...(parts.macScrolled ? _lastNotes : parts.notes),
        ...parts.status,
      ];
    }
    if (block.isEmpty) return const SizedBox.shrink();
    var rows = rewrapRows(
      block,
      sourceCols: grid.columns,
      cols: _phoneCols(size),
    );
    // The prompt sits at the bottom of the screen.
    while (rows.isNotEmpty && rows.last.every((r) => r.text.trim().isEmpty)) {
      rows.removeLast();
    }
    if (rows.length > 18) rows = rows.sublist(rows.length - 18);
    final cell = measureCell(_fontSize);
    return Container(
      constraints: BoxConstraints(maxHeight: size.height * 0.5),
      decoration: BoxDecoration(
        color: grid.background ?? theme.bg,
        border: asking
            ? Border(top: BorderSide(color: theme.flash, width: 1.5))
            : null,
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: ListView(
        reverse: true,
        shrinkWrap: true,
        children: [
          for (final r in rows.reversed)
            SizedBox(
              height: cell.height,
              child: TerminalRow(runs: r, cell: cell),
            ),
        ],
      ),
    );
  }

  Widget _buildGrid(ThemeController theme, Size size) {
    final grid = _grid;
    if (grid == null) {
      return Center(
        child: _error == null
            ? SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: theme.accent,
                ),
              )
            : Icon(Icons.cloud_off, color: theme.muted),
      );
    }
    // The Mac terminal keeps its size; re-wrap its text for the phone.
    final cell = measureCell(_fontSize);
    final rows = rewrapRows(
      gridRunRows(grid, theme.terminal, _fontSize),
      sourceCols: grid.columns,
      cols: _phoneCols(size),
    );
    return ListView.builder(
      reverse: true, // anchored to the bottom like a terminal
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
      itemCount: rows.length,
      itemExtent: cell.height,
      itemBuilder: (context, i) =>
          TerminalRow(runs: rows[rows.length - 1 - i], cell: cell),
    );
  }
}

/// Width and height of one terminal cell at [fontSize] in the bundled mono font.
final Map<double, Size> _cellCache = {};
Size measureCell(double fontSize) {
  return _cellCache.putIfAbsent(fontSize, () {
    final tp = TextPainter(
      text: TextSpan(
        text: 'MMMMMMMMMM',
        style: TextStyle(
          fontFamily: kMonoFont,
          fontFamilyFallback: kMonoFallback,
          fontSize: fontSize,
          height: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return Size(tp.width / 10, tp.height);
  });
}

/// A run of text that occupies [cells] terminal cells starting at [column].
class TerminalRun {
  const TerminalRun(this.column, this.cells, this.text, this.style);
  final int column;
  final int cells;
  final String text;
  final TextStyle style;
}

/// One terminal row, painted cell-exact: every run starts at its own column and
/// is squeezed to its cell count, so glyphs drawn from a fallback font
/// (Claude Code's ⏺ ⎿ ⏵ ✻, emoji…) can't push the rest of the row off screen.
class TerminalRow extends StatelessWidget {
  const TerminalRow({super.key, required this.runs, required this.cell});
  final List<TerminalRun> runs;
  final Size cell;

  String get plainText {
    final b = StringBuffer();
    for (final r in runs) {
      while (b.length < r.column) {
        b.write(' ');
      }
      b.write(r.text);
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final cols = runs.isEmpty ? 0 : runs.last.column + runs.last.cells;
    return CustomPaint(
      size: Size(cols * cell.width, cell.height),
      painter: _RowPainter(runs, cell),
    );
  }
}

class _RowPainter extends CustomPainter {
  _RowPainter(this.runs, this.cell);
  final List<TerminalRun> runs;
  final Size cell;

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in runs) {
      final x = r.column * cell.width;
      final w = r.cells * cell.width;
      final bg = r.style.background;
      if (bg != null) {
        canvas.drawRect(Rect.fromLTWH(x, 0, w, cell.height), bg);
      }
      if (r.text.trim().isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(text: r.text, style: r.style.copyWith(background: null)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final sx = runScale(tp.width, r.cells, cell.width);
      canvas.save();
      canvas.translate(x, (cell.height - tp.height) / 2);
      if (sx != 1) canvas.scale(sx, 1);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(_RowPainter old) => old.runs != runs || old.cell != cell;
}

/// Horizontal scale that makes text [painted] px wide fill exactly [cells]
/// cells; 1 when it already does (within half a pixel).
double runScale(double painted, int cells, double cellWidth) {
  final want = cells * cellWidth;
  if (painted <= 0 || (painted - want).abs() < 0.5) return 1;
  return want / painted;
}

/// Turns a render grid into one [TerminalRow] per terminal row (scrollback first).
List<Widget> buildTerminalRows(
  RenderGrid grid,
  TerminalTheme theme,
  double fontSize,
) {
  final cell = measureCell(fontSize);
  return [
    for (final runs in gridRunRows(grid, theme, fontSize))
      TerminalRow(runs: runs, cell: cell),
  ];
}

/// The runs of every row of [grid] (scrollback first), styled, with the cursor
/// as its own run, and blank rows below the cursor trimmed.
List<List<TerminalRun>> gridRunRows(
  RenderGrid grid,
  TerminalTheme theme,
  double fontSize,
) {
  final defaultFg = grid.foreground ?? theme.foreground;
  final defaultBg = grid.background ?? theme.background;
  final base = TextStyle(
    fontFamily: kMonoFont,
    fontFamilyFallback: kMonoFallback,
    fontSize: fontSize,
    height: 1.2,
    color: defaultFg,
  );

  final out = <List<TerminalRun>>[];
  void addRows(List<GridSpan> spans, int count, {bool withCursor = false}) {
    final byRow = <int, List<GridSpan>>{};
    for (final s in spans) {
      (byRow[s.row] ??= []).add(s);
    }
    for (var r = 0; r < count; r++) {
      final rowSpans = [...?byRow[r]]
        ..sort((a, b) => a.column.compareTo(b.column));
      final runs = <TerminalRun>[];
      final cursor =
          withCursor &&
              grid.cursor != null &&
              grid.cursor!.visible &&
              grid.cursor!.row == r
          ? grid.cursor!.column
          : -1;
      var cursorDrawn = false;
      for (final s in rowSpans) {
        final style = _styleFor(
          grid.styles[s.styleId],
          base,
          defaultFg,
          defaultBg,
        );
        final chars = s.text.characters.toList();
        if (cursor >= s.column &&
            cursor < s.column + s.cellWidth &&
            chars.length == s.cellWidth) {
          // Split the span around the cursor cell.
          final i = cursor - s.column;
          if (i > 0) {
            runs.add(
              TerminalRun(s.column, i, chars.sublist(0, i).join(), style),
            );
          }
          runs.add(
            TerminalRun(cursor, 1, chars[i], _cursorStyle(base, grid, theme)),
          );
          if (i + 1 < chars.length) {
            runs.add(
              TerminalRun(
                cursor + 1,
                chars.length - i - 1,
                chars.sublist(i + 1).join(),
                style,
              ),
            );
          }
          cursorDrawn = true;
        } else {
          runs.add(TerminalRun(s.column, s.cellWidth, s.text, style));
        }
      }
      if (cursor >= 0 && !cursorDrawn) {
        runs.add(TerminalRun(cursor, 1, ' ', _cursorStyle(base, grid, theme)));
        runs.sort((a, b) => a.column.compareTo(b.column));
      }
      out.add(runs);
    }
  }

  if (grid.scrollbackSpans.isNotEmpty) {
    addRows(grid.scrollbackSpans, grid.scrollbackRows);
  }
  addRows(grid.spans, grid.rows, withCursor: true);
  // Trim trailing blank rows below the cursor so short sessions sit at the bottom.
  final lastUsed = max(
    grid.cursor?.row ?? 0,
    grid.spans.fold<int>(
      0,
      (m, s) => s.text.trim().isEmpty ? m : max(m, s.row),
    ),
  );
  final trailing = grid.rows - 1 - lastUsed;
  if (trailing > 0 && out.length > trailing) {
    out.removeRange(out.length - trailing, out.length);
  }
  return out;
}

TextStyle _cursorStyle(TextStyle base, RenderGrid grid, TerminalTheme theme) {
  final t = grid.theme ?? theme;
  return base.copyWith(
    color: t.cursorText,
    background: Paint()..color = t.cursor,
  );
}

TextStyle _styleFor(
  CellStyle? st,
  TextStyle base,
  Color defaultFg,
  Color defaultBg,
) {
  if (st == null) return base;
  var fg = st.foreground ?? defaultFg;
  Color? bg = st.backgroundIsDefault ? null : st.background;
  if (st.inverse) {
    final f = fg;
    fg = st.background ?? defaultBg;
    bg = f;
  }
  if (st.faint) fg = fg.withValues(alpha: 0.6);
  if (st.invisible) fg = Colors.transparent;
  return base.copyWith(
    color: fg,
    background: bg == null ? null : (Paint()..color = bg),
    fontWeight: st.bold ? FontWeight.bold : null,
    fontStyle: st.italic ? FontStyle.italic : null,
    decoration: st.underline
        ? TextDecoration.underline
        : st.strikethrough
        ? TextDecoration.lineThrough
        : null,
    decorationColor: fg,
  );
}
