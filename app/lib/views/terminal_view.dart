import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../api/bridge_client.dart';
import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import '../widgets/input_bar.dart';

/// One terminal tab: a live, colored mirror of the cmux render grid plus the
/// input bar. Only the active tab polls and (when "fit to phone" is on) holds a
/// phone-sized viewport on the Mac terminal.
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

class _TerminalTabState extends State<TerminalTab> {
  RenderGrid? _grid;
  String _gridSig = '';
  String? _error;
  Timer? _timer;
  bool _inflight = false;
  double _fontSize = 12;
  double _baseFontSize = 12;
  Size? _viewSize;
  String? _clientId; // non-null while we hold a phone viewport on the Mac
  int _transitionErrors = 0;
  Map<String, dynamic>? _inputState;
  int _inputStateTick = 0;

  late AppState _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppStateScope.read(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncActive());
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
    } else {
      _timer?.cancel();
      _timer = null;
      _releaseViewport();
    }
  }

  bool get _fit => _app.shouldFit(widget.surface.id);

  void _releaseViewport() {
    final id = _clientId;
    if (id == null) return;
    _clientId = null;
    _app.client.releaseViewport(widget.surface.id, id);
  }

  ({int cols, int rows})? _phoneViewport() {
    final size = _viewSize;
    if (size == null) return null;
    final m = _measureCell(_fontSize);
    final cols = max(20, (size.width / m.width).floor());
    final rows = max(8, (size.height / m.height).floor());
    return (cols: cols, rows: rows);
  }

  Future<void> _tick() async {
    if (_inflight || !mounted || !widget.active || !_app.isForeground) {
      if (!_app.isForeground) _releaseViewport();
      return;
    }
    _inflight = true;
    try {
      Map<String, dynamic> result;
      final vp = _fit ? _phoneViewport() : null;
      if (vp != null) {
        _clientId ??=
            'android-${_app.deviceTag}-${Random().nextInt(1 << 32).toRadixString(16)}';
        result = await _app.client.replay(
          widget.surface.id,
          clientId: _clientId,
          columns: vp.cols,
          rows: vp.rows,
          deviceName: 'Android phone',
        );
      } else {
        _releaseViewport();
        result = await _app.client.replay(widget.surface.id);
      }
      _transitionErrors = 0;
      if (!mounted || !widget.active || _disposed) {
        // Became inactive while the request was in flight: give the size back.
        _releaseViewport();
        return;
      }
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
      // Agent prompt state drives the quick-reply chips; it changes slower.
      if (++_inputStateTick % 3 == 0) _refreshInputState();
    } on BridgeException catch (e) {
      if (e.code == 'detached') {
        // Someone (usually the Mac) took the terminal size back. Respect that:
        // stop resizing; the user can tap "Fit to phone" to take it again.
        _clientId = null;
        _app.disengage(widget.surface.id);
      } else if (e.code == 'viewport_transition') {
        // cmux is still resizing for us; keep the last frame. If it never
        // settles we were detached: give up rather than rejoin silently.
        if (++_transitionErrors > 12) {
          _clientId = null;
          _transitionErrors = 0;
          _app.disengage(widget.surface.id);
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
    super.dispose();
  }

  // Cell metrics for the mono font --------------------------------------------------

  static final Map<double, Size> _cellCache = {};

  static Size _measureCell(double fontSize) {
    return _cellCache.putIfAbsent(fontSize, () {
      final tp = TextPainter(
        text: TextSpan(
          text: 'MMMMMMMMMM',
          style: TextStyle(
            fontFamily: kMonoFont,
            fontSize: fontSize,
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return Size(tp.width / 10, tp.height);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    final app = AppStateScope.of(context);
    final fit = app.shouldFit(widget.surface.id);
    final canFit = app.fitToPhone(widget.surface.id) && !fit && _grid != null;
    final agent = app.selectedWorkspace?.agentFor(widget.surface.id);
    final bg = _grid?.background ?? theme.bg;

    return Column(
      children: [
        Expanded(
          child: Container(
            color: bg,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(
                  constraints.maxWidth - 8,
                  constraints.maxHeight - 4,
                );
                if (_viewSize != size) {
                  _viewSize = size;
                }
                return GestureDetector(
                  onScaleStart: fit ? (_) => _baseFontSize = _fontSize : null,
                  onScaleUpdate: fit
                      ? (d) {
                          final f = (_baseFontSize * d.scale).clamp(7.0, 22.0);
                          if ((f - _fontSize).abs() > 0.4) {
                            setState(() => _fontSize = (f * 2).round() / 2);
                          }
                        }
                      : null,
                  child: _buildGrid(theme, size, fit),
                );
              },
            ),
          ),
        ),
        if (canFit)
          Material(
            color: theme.surface,
            child: InkWell(
              onTap: () => app.engage(widget.surface.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Icon(Icons.fit_screen, size: 16, color: theme.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Showing the Mac size. Tap to fit to phone (resizes it on the Mac while you view).',
                        style: TextStyle(color: theme.muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_error != null)
          Container(
            width: double.infinity,
            color: theme.red.withValues(alpha: 0.15),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              _error!,
              style: TextStyle(color: theme.red, fontSize: 12),
            ),
          ),
        InputBar(
          surfaceId: widget.surface.id,
          agent: agent,
          inputState: _inputState,
          onEngage: () => app.engage(widget.surface.id),
          onSent: () {
            app.engage(widget.surface.id);
            Future.delayed(const Duration(milliseconds: 120), _tick);
          },
        ),
      ],
    );
  }

  Widget _buildGrid(ThemeController theme, Size size, bool fit) {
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
    // With fit off, shrink the Mac-sized grid to the screen width (pinch to zoom).
    final fontSize = fit ? _fontSize : _fontForWidth(size.width, grid.columns);
    final cell = _measureCell(fontSize);
    final rows = _buildRows(grid, theme, fontSize);
    final list = ListView.builder(
      reverse: true, // anchored to the bottom like a terminal
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
      itemCount: rows.length,
      itemExtent: cell.height,
      itemBuilder: (context, i) => rows[rows.length - 1 - i],
    );
    if (fit) return list;
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      constrained: true,
      child: list,
    );
  }

  double _fontForWidth(double width, int columns) {
    final perPoint = _measureCell(10).width / 10;
    return (width / (columns * perPoint)).clamp(3.0, 16.0);
  }

  List<Widget> _buildRows(
    RenderGrid grid,
    ThemeController theme,
    double fontSize,
  ) => buildTerminalRows(grid, theme.terminal, fontSize);
}

/// Turns a render grid into one Text.rich per terminal row (scrollback first).
List<Widget> buildTerminalRows(
  RenderGrid grid,
  TerminalTheme theme,
  double fontSize,
) {
  final defaultFg = grid.foreground ?? theme.foreground;
  final defaultBg = grid.background ?? theme.background;
  final base = TextStyle(
    fontFamily: kMonoFont,
    fontSize: fontSize,
    height: 1.2,
    color: defaultFg,
  );

  final out = <Widget>[];
  void addRows(List<GridSpan> spans, int count, {bool withCursor = false}) {
    final byRow = <int, List<GridSpan>>{};
    for (final s in spans) {
      (byRow[s.row] ??= []).add(s);
    }
    for (var r = 0; r < count; r++) {
      final rowSpans = [...?byRow[r]]
        ..sort((a, b) => a.column.compareTo(b.column));
      final children = <InlineSpan>[];
      var col = 0;
      final cursor =
          withCursor &&
              grid.cursor != null &&
              grid.cursor!.visible &&
              grid.cursor!.row == r
          ? grid.cursor!.column
          : -1;
      void pad(int to) {
        if (to > col) {
          children.add(TextSpan(text: ' ' * (to - col)));
          col = to;
        }
      }

      for (final s in rowSpans) {
        pad(s.column);
        final st = grid.styles[s.styleId];
        var style = _styleFor(st, base, defaultFg, defaultBg);
        if (cursor >= s.column &&
            cursor < s.column + s.cellWidth &&
            s.text.length == s.cellWidth) {
          // Split the span around the cursor cell.
          final i = cursor - s.column;
          if (i > 0) {
            children.add(TextSpan(text: s.text.substring(0, i), style: style));
          }
          children.add(
            TextSpan(
              text: s.text.substring(i, i + 1),
              style: _cursorStyle(base, grid, theme),
            ),
          );
          if (i + 1 < s.text.length) {
            children.add(TextSpan(text: s.text.substring(i + 1), style: style));
          }
        } else {
          children.add(TextSpan(text: s.text, style: style));
        }
        col = s.column + s.cellWidth;
      }
      if (cursor >= col) {
        pad(cursor);
        children.add(
          TextSpan(text: ' ', style: _cursorStyle(base, grid, theme)),
        );
        col++;
      }
      out.add(
        Text.rich(
          TextSpan(style: base, children: children),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
        ),
      );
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
