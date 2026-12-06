// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import '../widgets/command_box.dart';

/// Everything you can do with the bridge on the Mac, so nobody has to look
/// up the commands elsewhere.
class BridgeHelpScreen extends StatelessWidget {
  const BridgeHelpScreen({super.key});

  static const _commands = [
    (
      'Check the bridge',
      'Shows whether the bridge is running, the Mac\'s Tailscale name, and '
          'whether it can reach cmux. Start here when Shannon can\'t connect.',
      'shannon-bridge status',
    ),
    (
      'Show the pairing details again',
      'Shows the QR code and the Mac, port and token, to pair a new phone or '
          'after reinstalling Shannon.',
      'shannon-bridge pair',
    ),
    (
      'Restart the bridge',
      'If it seems stuck, or after updating it.',
      'shannon-bridge restart',
    ),
    (
      'Update the bridge',
      'Gets the latest version from Homebrew and restarts it.',
      'brew upgrade shannon-bridge && shannon-bridge restart',
    ),
    (
      'Change the token',
      'If the token may have leaked, or to cut off a phone you no longer use. '
          'Every phone has to pair again afterwards.',
      'shannon-bridge rotate',
    ),
    (
      'Run setup again',
      'Safe to repeat. Fixes the background service and cmux access, keeps '
          'the token, and shows the pairing details.',
      'shannon-bridge setup',
    ),
    (
      'Remove the bridge',
      'Removes the background service and the bridge from the Mac. Then use '
          '"Disconnect & forget this Mac" in Settings.',
      'shannon-bridge uninstall\nbrew uninstall shannon-bridge',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = CmuxTheme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Mac bridge')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            'The bridge is the small background service on your Mac that '
            'Shannon talks to. Run these in Terminal on the Mac.',
            style: TextStyle(color: t.muted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          const _Section('Can\'t connect?'),
          for (final tip in const [
            'Tailscale is switched on, on both the phone and the Mac, with the same account.',
            'cmux is open on the Mac.',
            'Run "shannon-bridge status" on the Mac: it says what\'s wrong.',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: TextStyle(color: t.muted)),
                  Expanded(
                    child: Text(tip, style: const TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          const _Section('Commands'),
          for (final (title, what, command) in _commands) ...[
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(what, style: TextStyle(color: t.muted, fontSize: 13)),
            const SizedBox(height: 8),
            CommandBox(command),
            const SizedBox(height: 20),
          ],
          Center(
            child: TextButton(
              onPressed: () => launchUrl(
                Uri.parse('https://github.com/DanielFerrariR/shannon#setup'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Full setup guide'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
          color: CmuxTheme.of(context).muted,
        ),
      ),
    );
  }
}
