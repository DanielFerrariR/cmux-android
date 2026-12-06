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
/// Only when the user turns on "Fit to phone" does the tab hold a
/// phone-sized viewport on the Mac terminal, so programs lay themselves out
/// for the phone (vim, htop, long output), while the tab is on screen.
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
  /// cmux's pane flash when a pane's notifications are dismissed: the
  /// unread ring goes, then blinks twice (timed from a screen recording:
  /// 170 ms up, 230 ms down, a 30 ms gap, again).
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 830),
  );
  late final Animation<double> _flashOpacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 170),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 230),
    TweenSequenceItem(tween: ConstantTween(0), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 170),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 230),
  ]).animate(_flash);
  StreamSubscription<String>? _flashSub;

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

  // Fit to phone.
  Size? _viewSize;
  String? _clientId; // set while we hold a phone viewport on the Mac
  DateTime? _fitSince; // when we asked cmux to size the terminal to us
  int _transitionErrors = 0;
  List<TranscriptMessage>? _messages;
  String? _transcriptVersion;
  bool _hasTranscript = false;

  /// Whether we know yet if this terminal has a conversation to show. Until we
  /// do, an agent tab shows a spinner rather than flashing the raw terminal.
  bool _transcriptKnown = false;

  /// The session's running subagents, and the one shown in place of the main
  /// conversation (null: the main one). Phone only: the Mac's view of the
  /// session doesn't change.
  List<SubAgent> _agents = const [];
  SubAgent? _viewing;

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
      _releaseViewport();
    }
  }

  bool get _fit => _app.fitToPhone(widget.surface.id);

  /// Gives the Mac terminal its size back, if we hold a viewport.
  void _releaseViewport() {
    final id = _clientId;
    if (id == null) return;
    _clientId = null;
    _fitSince = null;
    _app.client.releaseViewport(widget.surface.id, id);
  }

  /// The phone's terminal size at the current font size.
  ({int cols, int rows})? _phoneViewport() {
    final size = _viewSize;
    if (size == null) return null;
    final cell = measureCell(_fontSize);
    return (
      cols: max(20, (size.width / cell.width).floor()),
      rows: max(8, (size.height / cell.height).floor()),
    );
  }

  Future<void> _tick() async {
    if (_inflight || !mounted || !widget.active || !_app.isForeground) {
      if (!_app.isForeground) _releaseViewport();
      return;
    }
    _inflight = true;
    try {
      final vp = _fit ? _phoneViewport() : null;
      final Map<String, dynamic> result;
      if (vp != null) {
        if (_clientId == null) {
          _clientId =
              'android-${_app.deviceTag}-${Random().nextInt(1 << 32).toRadixString(16)}';
          _fitSince = DateTime.now();
        }
        result = await _app.client.replay(
          widget.surface.id,
          clientId: _clientId,
          columns: vp.cols,
          rows: vp.rows,
        );
      } else {
        // Read-only: the Mac terminal keeps its size; the phone re-wraps.
        _releaseViewport();
        result = await _app.client.replay(widget.surface.id);
      }
      _transitionErrors = 0;
      if (!mounted || !widget.active || _disposed) {
        // Left the tab while the request was out: give the size back.
        _releaseViewport();
        return;
      }
      final grid = RenderGrid.fromReplay(result);
      if (grid != null) {
        if (grid.theme != null) _app.theme.update(grid.theme!);
        final sig = grid.signature;
        // Waiting for cmux to fit the terminal: redraw anyway, so the
        // fallback shows up once the wait runs out.
        final fitting = vp != null && grid.columns != vp.cols;
        if (sig != _gridSig || _error != null || fitting) {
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
      if (e.code == 'detached') {
        // cmux dropped our viewer (e.g. the Mac took the size back): join
        // again with a fresh id on the next tick.
        _clientId = null;
      } else if (e.code == 'viewport_transition') {
        // cmux is still resizing for us: keep the last frame, and start over
        // if it never settles.
        if (++_transitionErrors > 12) {
          _clientId = null;
          _transitionErrors = 0;
        }
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      _inflight = false;
    }
  }

  void _viewAgent(SubAgent? a) {
    if (a?.id == _viewing?.id) return;
    setState(() {
      _viewing = a;
      _transcriptVersion = null;
      _messages = const [];
    });
    _refreshTranscript();
  }

  Future<void> _refreshTranscript() async {
    final viewing = _viewing;
    try {
      final Map<String, dynamic> r;
      try {
        r = await _app.client.transcript(
          widget.surface.id,
          since: _transcriptVersion,
          agent: viewing?.id,
        );
      } on BridgeException catch (e) {
        // The subagent's file is gone: back to the main conversation.
        if (e.status == 404 && viewing != null && viewing == _viewing) {
          _viewAgent(null);
          return;
        }
        rethrow;
      }
      // Switched to another conversation meanwhile: that fetch wins.
      if (!mounted || viewing != _viewing) return;
      final agents = SubAgent.listFrom(r['agents']);
      if (!_sameAgents(agents, _agents)) setState(() => _agents = agents);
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
      if (viewing == null) {
        _app.transcripts[widget.surface.id] = (
          available: true,
          messages: list,
          version: version,
        );
      }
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

  static bool _sameAgents(List<SubAgent> a, List<SubAgent> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i].id == b[i].id].every((x) => x);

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
    _releaseViewport();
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
    final showChat =
        app.agentConversations && _hasTranscript && _messages != null;
    // An agent tab whose conversation we haven't checked yet: wait for it
    // instead of showing the raw terminal for a moment.
    final waitForChat =
        app.agentConversations && agent != null && !_transcriptKnown;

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
                      app.dismissUnread(widget.surface.id, flash: true);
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
        _viewSize = size;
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
          // column count (or, fitted, the Mac terminal is sized to it).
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
        // Like cmux: a steady 2pt ring while unread; during the flash the
        // ring only blinks, at the same width.
        final flashing = _flash.isAnimating;
        if (!flashing && !unread) return const SizedBox.shrink();
        return Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: flashing
                  ? theme.flash.withValues(alpha: _flashOpacity.value)
                  : theme.flash,
              width: 2,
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
        if (_agents.isNotEmpty || _viewing != null) _agentBar(theme),
        Expanded(
          child: ChatView(
            key: ValueKey(_viewing?.id ?? ''),
            messages: _messages!,
          ),
        ),
        if (grid != null) _liveArea(theme, grid, size),
      ],
    );
  }

  /// Chips to switch the chat between the session and its running subagents.
  /// One that finished stays while you look at it.
  Widget _agentBar(ThemeController theme) {
    final viewing = _viewing;
    final agents = [
      ..._agents,
      if (viewing != null && !_agents.any((a) => a.id == viewing.id)) viewing,
    ];
    Widget chip(
      String label,
      String detail,
      bool selected,
      VoidCallback onTap, {
      bool done = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? theme.surfaceHigh : Colors.transparent,
              border: Border.all(
                color: selected ? theme.divider : Colors.transparent,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  done ? Icons.check_circle_outline : Icons.circle,
                  size: done ? 12 : 7,
                  color: done ? theme.success : theme.muted,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? theme.fg : theme.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: theme.muted, fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        children: [
          chip('main', '', viewing == null, () => _viewAgent(null)),
          for (final a in agents)
            chip(
              a.name,
              a.description,
              viewing?.id == a.id,
              () => _viewAgent(a),
              done: !_agents.any((x) => x.id == a.id),
            ),
        ],
      ),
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
    // Shown as it is: the input box, or whatever dialog Claude shows.
    final asking = _awaitingHuman;
    final block = claudeLiveBlock(screen);
    if (block.isEmpty) return const SizedBox.shrink();
    final rows = rewrapRows(
      block,
      sourceCols: grid.columns,
      cols: _phoneCols(size),
    );
    final cell = measureCell(_fontSize);
    return Container(
      constraints: BoxConstraints(maxHeight: size.height * 0.6),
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
    if (_fit) return _buildFitted(theme, grid);
    // The Mac terminal keeps its size; re-wrap its text for the phone.
    final cell = measureCell(_fontSize);
    var source = gridRunRows(grid, theme.terminal, _fontSize);
    final rows = rewrapRows(
      source,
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

  /// Fitted: the terminal is the phone's size, so its rows are shown as they
  /// are. Until cmux has resized it, a frame is still Mac-wide: wait for the
  /// fitted one rather than show the old screen, and if it takes too long,
  /// shrink the frame to the width instead of cutting it off.
  Widget _buildFitted(ThemeController theme, RenderGrid grid) {
    final vp = _phoneViewport();
    final since = _fitSince;
    final stale = vp != null && grid.columns != vp.cols;
    if (stale &&
        (since == null ||
            DateTime.now().difference(since) < const Duration(seconds: 4))) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.accent,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Fitting to phone…',
              style: TextStyle(color: theme.muted, fontSize: 12),
            ),
          ],
        ),
      );
    }
    final width = _viewSize?.width ?? 0;
    final perPoint = measureCell(10).width / 10;
    final fontSize = grid.columns * measureCell(_fontSize).width > width + 0.5
        ? ((width / (grid.columns * perPoint) * 2).floorToDouble() / 2).clamp(
            3.0,
            _fontSize,
          )
        : _fontSize;
    final cell = measureCell(fontSize);
    final rows = gridRunRows(grid, theme.terminal, fontSize);
    return ListView.builder(
      reverse: true,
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
