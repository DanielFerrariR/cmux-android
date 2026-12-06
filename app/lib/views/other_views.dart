import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';

/// Polls while `active`; subclasses implement [poll].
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

class _BrowserTabState extends State<BrowserTab> with _ActivePolling {
  Uint8List? _png;
  String? _url;
  String? _title;
  double? _cssWidth;
  String? _error;

  /// The area the page is shown in; the hidden browser renders at this size.
  Size? _size;
  final _typeCtl = TextEditingController();

  @override
  bool get isActive => widget.active;
  @override
  Duration get interval => const Duration(milliseconds: 1200);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => syncPolling());
  }

  @override
  void didUpdateWidget(covariant BrowserTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) syncPolling();
  }

  @override
  void dispose() {
    _typeCtl.dispose();
    super.dispose();
  }

  @override
  Future<void> poll() async {
    try {
      final size = _size;
      if (size == null) return; // laid out on the next frame
      final r = await AppStateScope.read(context).client.browserShot(
        widget.surface.id,
        width: size.width,
        height: size.height,
        dpr: MediaQuery.devicePixelRatioOf(context),
      );
      final b64 = r['jpeg_base64'] as String?;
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
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (mounted) unawaited(poll());
  }

  void _openOnPhone() {
    final u = _url;
    if (u == null) return;
    final uri = Uri.tryParse(u);
    if (uri == null) return;
    final host = uri.host;
    if (host == 'localhost' || host == '127.0.0.1' || host == '0.0.0.0') {
      showDialog<void>(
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
                icon: const Icon(Icons.open_in_new, size: 20),
                tooltip: 'Open on phone',
                onPressed: _openOnPhone,
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final size = Size(c.maxWidth, c.maxHeight);
              if (size != _size) {
                final first = _size == null;
                _size = size;
                if (first) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && widget.active) poll();
                  });
                }
              }
              return _png == null
                  ? Center(
                      child: _error != null
                          ? Text(_error!, style: TextStyle(color: t.muted))
                          : CircularProgressIndicator(color: t.accent),
                    )
                  : Builder(
                      builder: (context) {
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
    unawaited(
      _act(() => client.browserNav(widget.surface.id, 'navigate', url: url)),
    );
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
