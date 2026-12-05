// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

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

  Future<void> _scan() async {
    final value = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const _ScanScreen()));
    if (value != null) _applySetupLink(value);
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
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _busy ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan setup QR'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Run bridge/install.sh on the Mac; it prints a QR code and a cmux-bridge:// link.',
              style: TextStyle(color: t.muted, fontSize: 12),
              textAlign: TextAlign.center,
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
                labelText: 'Mac Tailscale name or IP',
                hintText: 'my-mac or 100.x.y.z (or paste a setup link)',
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
                labelText: 'Bridge token',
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

class _ScanScreen extends StatefulWidget {
  const _ScanScreen();

  @override
  State<_ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<_ScanScreen> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan setup QR')),
      body: MobileScanner(
        onDetect: (capture) {
          if (_done) return;
          for (final b in capture.barcodes) {
            final v = b.rawValue;
            if (v != null && v.startsWith('cmux-bridge://')) {
              _done = true;
              Navigator.of(context).pop(v);
              return;
            }
          }
        },
      ),
    );
  }
}
