// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/bridge_client.dart';
import '../api/connection.dart';
import '../theme.dart';

/// First-run setup: where the cmux-bridge lives on the tailnet and its token.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, this.initial, required this.onConnected});

  final BridgeConnection? initial;
  final void Function(BridgeConnection) onConnected;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

const _installCommand = 'brew install danielferrarir/tap/shannon-bridge';
const _guideUrl = 'https://github.com/DanielFerrariR/shannon#setup';

class _ConnectScreenState extends State<ConnectScreen> {
  late final _host = TextEditingController(text: widget.initial?.host ?? '');
  late final _port = TextEditingController(
    text: '${widget.initial?.port ?? 7799}',
  );
  late final _token = TextEditingController(text: widget.initial?.token ?? '');
  bool _busy = false;
  String? _error;
  bool _showToken = false;

  void _applySetupLink(String raw) {
    final c = BridgeConnection.parseSetupLink(raw);
    if (c == null) {
      setState(() => _error = 'Not a cmux-bridge setup link');
      return;
    }
    setState(() {
      _host.text = c.host;
      _port.text = '${c.port}';
      _token.text = c.token;
      _error = null;
    });
    _connect();
  }

  static const _scanner = MethodChannel('shannon/scan');

  /// Scans the setup QR code with ZXing, in a native screen.
  Future<void> _scan() async {
    final String? value;
    try {
      value = await _scanner.invokeMethod<String>('scanQr', {
        'prompt': 'Scan the QR code that shannon-bridge shows on your Mac',
      });
    } on PlatformException catch (e) {
      setState(() => _error = 'Scanner unavailable: ${e.message}');
      return;
    }
    if (value != null && mounted) _applySetupLink(value);
  }

  Future<void> _connect() async {
    final host = _host.text.trim();
    final token = _token.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 7799;
    if (host.isEmpty || token.isEmpty) {
      setState(() => _error = 'Host and token are required');
      return;
    }
    if (host.startsWith('cmux-bridge://')) {
      _applySetupLink(host);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final conn = BridgeConnection(host: host, port: port, token: token);
    final client = BridgeClient(conn);
    try {
      final h = await client.health();
      if (h['ok'] != true) throw BridgeException('Bridge did not answer');
      if (h['cmux'] != true) {
        throw BridgeException(
          'Bridge is up but cannot reach cmux on the Mac. Is cmux running, and can the bridge use its socket?',
        );
      }
      await conn.save();
      widget.onConnected(conn);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          children: [
            Text(
              'shannon',
              style: TextStyle(
                fontFamily: kMonoFont,
                fontFamilyFallback: kMonoFallback,
                fontSize: 40,
                fontWeight: FontWeight.bold,
                color: t.accent,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Claude Code on your phone, through the cmux on your Mac, over Tailscale.',
              style: TextStyle(color: t.muted),
            ),
            const SizedBox(height: 24),
            const _Step(
              n: 1,
              title: 'Connect both devices with Tailscale',
              body: 'Install Tailscale on your Mac and on this phone, sign in to the same account on both, and keep it switched on.',
              links: [('Get Tailscale', 'https://tailscale.com/download')],
            ),
            const _Step(
              n: 2,
              title: 'Install the bridge on your Mac',
              body: 'The bridge is a small background service that lets this app reach cmux. With cmux and Homebrew installed, open Terminal on the Mac and run:',
              links: [
                ('Get cmux', 'https://cmux.com'),
                ('Get Homebrew', 'https://brew.sh'),
              ],
              command: '$_installCommand\nshannon-bridge setup',
            ),
            const _Step(
              n: 3,
              title: 'Pair this phone',
              body: 'The command ends by showing a QR code. Tap Scan setup QR and point the camera at it. Or type the Mac, port and token it lists into the fields below. To show them again, run: shannon-bridge pair',
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan setup QR'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(_guideUrl),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('Full setup guide and troubleshooting'),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(child: Divider(color: t.divider)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    'or enter manually',
                    style: TextStyle(color: t.muted, fontSize: 12),
                  ),
                ),
                Expanded(child: Divider(color: t.divider)),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _host,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Mac',
                hintText: 'Tailscale name or 100.x address, or a setup link',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Port'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _token,
              obscureText: !_showToken,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Token',
                suffixIcon: IconButton(
                  icon: Icon(
                    _showToken ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showToken = !_showToken),
                ),
              ),
            ),
            const SizedBox(height: 20),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: t.danger)),
              ),
            OutlinedButton(
              onPressed: _busy ? null : _connect,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              child: _busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: t.accent,
                      ),
                    )
                  : const Text('Connect'),
            ),
            const SizedBox(height: 24),
            Text(
              'Make sure the Tailscale app is connected on this phone. Traffic never leaves your tailnet.',
              style: TextStyle(color: t.muted, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// One numbered setup step, with an optional link or copyable command.
class _Step extends StatelessWidget {
  const _Step({
    required this.n,
    required this.title,
    required this.body,
    this.links = const [],
    this.command,
  });

  final int n;
  final String title;
  final String body;
  final List<(String, String)> links;
  final String? command;

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    final mono = TextStyle(
      fontFamily: kMonoFont,
      fontFamilyFallback: kMonoFallback,
      fontSize: 10.5,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: t.accent,
            child: Text(
              '$n',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: t.bg,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(color: t.muted, fontSize: 13)),
                if (links.isNotEmpty)
                  Wrap(
                    spacing: 16,
                    children: [
                      for (final (label, url) in links)
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => launchUrl(
                            Uri.parse(url),
                            mode: LaunchMode.externalApplication,
                          ),
                          child: Text(label),
                        ),
                    ],
                  ),
                if (command != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: t.divider),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SelectableText(command!, style: mono),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy',
                          icon: const Icon(Icons.copy, size: 18),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: command!));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Copied')),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
