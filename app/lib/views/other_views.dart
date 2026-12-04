import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/bridge_client.dart';
import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';

/// Polls while [active]; subclasses implement [poll].
mixin _ActivePolling<T extends StatefulWidget> on State<T> {
  Timer? _timer;
  bool _busy = false;

  bool get isActive;
  Duration get interval;
  Future<void> poll();

  void syncPolling() {
    if (isActive) {
      _timer ??= Timer.periodic(interval, (_) => _run());
      _run();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _run() async {
    if (_busy || !mounted || !AppStateScope.read(context).isForeground) return;
    _busy = true;
    try {
      await poll();
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

// -----------------------------------------------------------------------------
// Markdown
// -----------------------------------------------------------------------------

class MarkdownTab extends StatefulWidget {
  const MarkdownTab({super.key, required this.surface, required this.active});
  final SurfaceInfo surface;
  final bool active;

  @override
  State<MarkdownTab> createState() => _MarkdownTabState();
}

class _MarkdownTabState extends State<MarkdownTab> with _ActivePolling {
  String? _content;
  String? _path;
  num? _mtime;
  String? _error;

  @override
  bool get isActive => widget.active;
  @override
  Duration get interval => const Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => syncPolling());
  }

  @override
  void didUpdateWidget(covariant MarkdownTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) syncPolling();
  }

  @override
  Future<void> poll() async {
    try {
      final r = await AppStateScope.read(context).client
          .markdown(widget.surface.id);
      final mtime = r['mtime_ms'] as num?;
      if (mtime != _mtime || _content == null) {
        setState(() {
          _content = r['content'] as String? ?? '';
          _path = r['path'] as String?;
          _mtime = mtime;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    if (_content == null) {
      return Center(
        child: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, style: TextStyle(color: t.muted)),
              )
            : CircularProgressIndicator(color: t.accent),
      );
    }
    final base = Theme.of(context).textTheme;
    final sheet = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: base.bodyMedium?.copyWith(color: t.fg, height: 1.45),
      h1: base.headlineSmall?.copyWith(
        color: t.fg,
        fontWeight: FontWeight.w700,
      ),
      h2: base.titleLarge?.copyWith(color: t.fg, fontWeight: FontWeight.w700),
      h3: base.titleMedium?.copyWith(color: t.fg, fontWeight: FontWeight.w600),
      a: TextStyle(color: t.attention, decoration: TextDecoration.underline),
      code: TextStyle(
        fontFamily: kMonoFont,
        fontFamilyFallback: kMonoFallback,
        fontSize: 13,
        color: t.fg,
        backgroundColor: t.surfaceHigh,
      ),
      codeblockDecoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.divider),
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: t.divider, width: 3)),
      ),
      tableBorder: TableBorder.all(color: t.divider),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.divider)),
      ),
      listBullet: TextStyle(color: t.muted),
    );
    return Column(
      children: [
        if (_path != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: t.surface,
            child: Text(
              _path!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: kMonoFont,
                fontFamilyFallback: kMonoFallback,
                fontSize: 11,
                color: t.muted,
              ),
            ),
          ),
        Expanded(
          child: Markdown(
            data: _content!,
            selectable: true,
            styleSheet: sheet,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            onTapLink: (text, href, title) {
              if (href != null &&
                  (href.startsWith('http://') || href.startsWith('https://'))) {
                launchUrl(
                  Uri.parse(href),
                  mode: LaunchMode.externalApplication,
                );
              }
            },
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Browser
// -----------------------------------------------------------------------------

class BrowserTab extends StatefulWidget {
  const BrowserTab({super.key, required this.surface, required this.active});
  final SurfaceInfo surface;
  final bool active;

  @override
  State<BrowserTab> createState() => _BrowserTabState();
}

class _BrowserTabState extends State<BrowserTab>
    with _ActivePolling, WidgetsBindingObserver {
  Uint8List? _png;
  late final BridgeClient _client;

  /// "Fit to phone": the Mac renders the page at the phone's size while this
  /// tab is on screen. Off by default, remembered per tab.
  bool _fit = false;
  String get _fitKey => 'browser_fit_${widget.surface.id}';

  /// The viewport set on the Mac (null: the pane's own size), and the one
  /// the phone's layout wants.
  Size? _viewport;
  Size? _wanted;
  bool _foreground = true;
  String? _url;
  String? _title;
  double? _cssWidth;
  String? _error;
  final _typeCtl = TextEditingController();

  @override
  bool get isActive => widget.active;
  @override
  Duration get interval => const Duration(milliseconds: 1200);

  @override
  void initState() {
    super.initState();
    _client = AppStateScope.read(context).client;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => syncPolling());
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() => _fit = p.getBool(_fitKey) ?? false);
      _syncViewport();
    });
  }

  @override
  void didUpdateWidget(covariant BrowserTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) {
      syncPolling();
      _syncViewport();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncViewport();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_viewport != null) {
      _client.browserViewportReset(widget.surface.id).catchError((_) => null);
    }
    _typeCtl.dispose();
    super.dispose();
  }

  void _toggleFit() {
    setState(() => _fit = !_fit);
    SharedPreferences.getInstance().then((p) => p.setBool(_fitKey, _fit));
    _syncViewport();
  }

  /// Sets the Mac's viewport to the phone's size while fitting and on
  /// screen; otherwise back to the pane's own size.
  Future<void> _syncViewport() async {
    final want = _fit && widget.active && _foreground ? _wanted : null;
    if (want == _viewport) return;
    final sid = widget.surface.id;
    final before = _viewport;
    _viewport = want;
    try {
      if (want == null) {
        await _client.browserViewportReset(sid);
      } else {
        await _client.browserViewport(
          sid,
          want.width.round().clamp(1, 4096),
          want.height.round().clamp(1, 4096),
        );
      }
    } catch (_) {
      _viewport = before;
    }
    if (mounted && widget.active) poll();
  }

  @override
  Future<void> poll() async {
    try {
      final r = await AppStateScope.read(context).client
          .browserShot(widget.surface.id);
      final b64 = r['png_base64'] as String?;
      if (!mounted) return;
      setState(() {
        if (b64 != null) _png = base64Decode(b64);
        _url = r['url'] as String?;
        _title = r['title'] as String?;
        _cssWidth = (r['css_width'] as num?)?.toDouble();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _act(Future<dynamic> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    await Future.delayed(const Duration(milliseconds: 250));
    if (mounted) poll();
  }

  void _openOnPhone() {
    final u = _url;
    if (u == null) return;
    final uri = Uri.tryParse(u);
    if (uri == null) return;
    final host = uri.host;
    if (host == 'localhost' || host == '127.0.0.1' || host == '0.0.0.0') {
      showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Local URL'),
          content: Text(
            '$u only exists on the Mac. Open it through the Mac\'s Tailscale address instead? '
            'This only works if the dev server listens on all interfaces.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                final mac = AppStateScope.read(context).connection.host;
                launchUrl(
                  uri.replace(host: mac),
                  mode: LaunchMode.externalApplication,
                );
              },
              child: const Text('Open via Mac'),
            ),
          ],
        ),
      );
      return;
    }
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final client = AppStateScope.read(context).client;
    final sid = widget.surface.id;
    return Column(
      children: [
        Container(
          color: t.surface,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, size: 20),
                onPressed: () => _act(() => client.browserNav(sid, 'back')),
              ),
              IconButton(
                icon: const Icon(Icons.arrow_forward, size: 20),
                onPressed: () => _act(() => client.browserNav(sid, 'forward')),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: () => _act(() => client.browserNav(sid, 'reload')),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: _navigateDialog,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_title != null && _title!.isNotEmpty)
                        Text(
                          _title!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: t.fg),
                        ),
                      Text(
                        _url ?? '…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: t.muted),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  _fit ? Icons.smartphone : Icons.desktop_windows_outlined,
                  size: 20,
                  color: _fit ? t.accent : null,
                ),
                tooltip: _fit
                    ? 'Fit to phone: on (the Mac shows it at phone size)'
                    : 'Fit to phone: off',
                onPressed: _toggleFit,
              ),
              IconButton(
                icon: const Icon(Icons.open_in_new, size: 20),
                tooltip: 'Open on phone',
                onPressed: _openOnPhone,
              ),
            ],
          ),
        ),
        Expanded(
          child: _png == null
              ? Center(
                  child: _error != null
                      ? Text(_error!, style: TextStyle(color: t.muted))
                      : CircularProgressIndicator(color: t.accent),
                )
              : LayoutBuilder(
                  builder: (context, c) {
                    final size = Size(c.maxWidth, c.maxHeight);
                    if (size != _wanted) {
                      _wanted = size;
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _syncViewport(),
                      );
                    }
                    return GestureDetector(
                      onTapUp: (d) {
                        final cssW = _cssWidth;
                        if (cssW == null || cssW == 0) return;
                        // The image is fit to width: phone px → page CSS px.
                        final scale = cssW / c.maxWidth;
                        _act(
                          () => client.browserTap(
                            sid,
                            d.localPosition.dx * scale,
                            d.localPosition.dy * scale,
                          ),
                        );
                      },
                      onVerticalDragEnd: (d) {
                        final cssW = _cssWidth ?? c.maxWidth;
                        final v = d.primaryVelocity ?? 0;
                        final dy =
                            (-v / 3).clamp(-1500.0, 1500.0) *
                            (cssW / c.maxWidth);
                        _act(() => client.browserScroll(sid, 0, dy));
                      },
                      child: Container(
                        color: t.bg,
                        alignment: Alignment.topCenter,
                        child: Image.memory(
                          _png!,
                          gaplessPlayback: true,
                          fit: BoxFit.fitWidth,
                          width: c.maxWidth,
                        ),
                      ),
                    );
                  },
                ),
        ),
        Container(
          color: t.surface,
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _typeCtl,
                    decoration: const InputDecoration(
                      hintText: 'Type into the focused field',
                    ),
                    onSubmitted: (_) => _sendType(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.keyboard_return),
                  tooltip: 'Enter',
                  onPressed: () =>
                      _act(() => client.browserPress(sid, 'Enter')),
                ),
                IconButton(
                  icon: Icon(Icons.send, color: t.accent),
                  onPressed: _sendType,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _sendType() {
    final text = _typeCtl.text;
    if (text.isEmpty) return;
    final client = AppStateScope.read(context).client;
    _act(() => client.browserType(widget.surface.id, text));
    _typeCtl.clear();
  }

  Future<void> _navigateDialog() async {
    final ctl = TextEditingController(text: _url ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Go to URL'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctl.text.trim()),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (v == null || v.isEmpty || !mounted) return;
    final url = v.contains('://') ? v : 'https://$v';
    final client = AppStateScope.read(context).client;
    _act(() => client.browserNav(widget.surface.id, 'navigate', url: url));
  }
}

// -----------------------------------------------------------------------------
// Anything else: a screenshot of the cmux window
// -----------------------------------------------------------------------------

class SnapshotTab extends StatefulWidget {
  const SnapshotTab({super.key, required this.surface, required this.active});
  final SurfaceInfo surface;
  final bool active;

  @override
  State<SnapshotTab> createState() => _SnapshotTabState();
}

class _SnapshotTabState extends State<SnapshotTab> {
  Uint8List? _img;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.active) _load();
    });
  }

  @override
  void didUpdateWidget(covariant SnapshotTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final b64 = await AppStateScope.read(context).client.windowShot();
      if (mounted) {
        setState(() => _img = b64 == null ? null : base64Decode(b64));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: t.surface,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${widget.surface.kind} tab · snapshot of the cmux window',
                  style: TextStyle(color: t.muted, fontSize: 12),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: _load,
              ),
            ],
          ),
        ),
        Expanded(
          child: _img != null
              ? InteractiveViewer(
                  maxScale: 5,
                  child: Center(
                    child: Image.memory(_img!, gaplessPlayback: true),
                  ),
                )
              : Center(
                  child: _loading
                      ? CircularProgressIndicator(color: t.accent)
                      : Text(
                          _error ?? 'No snapshot',
                          style: TextStyle(color: t.muted),
                        ),
                ),
        ),
      ],
    );
  }
}
