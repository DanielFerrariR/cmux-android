import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../main.dart' show CmuxApp;
import '../services/notify_service.dart';
import '../theme.dart';
import 'bridge_help_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _notifications;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final running = await NotifyService.isRunning;
    if (mounted) setState(() => _notifications = running);
  }

  Future<void> _setNotifications(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('notifications_enabled', on);
    if (on) {
      final granted = await NotifyService.requestPermissions();
      if (!granted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Notification permission denied')),
          );
        }
        return;
      }
      await NotifyService.requestBatteryExemption();
      await NotifyService.start();
    } else {
      await NotifyService.stop();
    }
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final app = AppStateScope.of(context);
    final t = CmuxTheme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: Icon(
              Icons.lan,
              color: app.connected ? t.success : t.danger,
            ),
            title: Text(app.connection.label),
            subtitle: Text(
              app.connected
                  ? 'Connected over Tailscale'
                  : (app.error ?? 'Not connected'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.terminal),
            title: const Text('Mac bridge'),
            subtitle: const Text(
              'Commands to check it, pair again, update it or change the token',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const BridgeHelpScreen()),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('Agent notifications'),
            subtitle: const Text(
              'Keeps a quiet background connection so "agent finished" and "needs input" alerts reach this phone.',
            ),
            value: _notifications ?? false,
            onChanged: _notifications == null ? null : _setNotifications,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.forum_outlined),
            title: const Text('Agent conversations'),
            subtitle: const Text(
              'Show Claude Code tabs as a chat laid out for the phone. Off, '
              'they show the terminal itself; turn on Fit to phone in a '
              'tab\'s menu to size it to the phone.',
            ),
            value: app.agentConversations,
            onChanged: app.setAgentConversations,
          ),
          const ListTile(
            leading: Icon(Icons.battery_saver_outlined),
            title: Text('Allow running in background'),
            subtitle: Text(
              'Exempt Shannon from battery optimization so Android doesn\'t stop the connection.',
            ),
            onTap: NotifyService.requestBatteryExemption,
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Theme'),
            subtitle: const Text(
              'Follows the theme of the connected cmux, live.',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in [
                  t.bg,
                  t.termFg,
                  t.highlight,
                  t.red,
                  t.green,
                  t.yellow,
                  t.blue,
                ])
                  Container(
                    width: 14,
                    height: 14,
                    margin: const EdgeInsets.only(left: 3),
                    decoration: BoxDecoration(
                      color: c,
                      border: Border.all(color: t.divider),
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          ListTile(
            leading: Icon(Icons.logout, color: t.danger),
            title: const Text('Disconnect & forget this Mac'),
            onTap: () async {
              await NotifyService.stop();
              if (context.mounted) unawaited(CmuxApp.of(context).forget());
            },
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy policy'),
            subtitle: const Text('Shannon collects no data'),
            onTap: () => launchUrl(
              Uri.parse(
                'https://github.com/DanielFerrariR/shannon/blob/main/PRIVACY.md',
              ),
              mode: LaunchMode.externalApplication,
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Unofficial client. Not affiliated with manaflow / cmux.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
