import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';
import 'composer.dart';

/// Built-in commands, for a bridge too old to list the session's own.
const fallbackCommands = <SlashCommand>[
  SlashCommand('clear', 'Clear the conversation and start fresh'),
  SlashCommand('compact', 'Summarize the conversation to free up context'),
  SlashCommand('model', 'Choose the model'),
  SlashCommand('resume', 'Resume an earlier conversation'),
  SlashCommand('review', 'Review a pull request'),
  SlashCommand('cost', 'Show the cost and duration of this session'),
  SlashCommand('context', 'Show what is using the context window'),
  SlashCommand('init', 'Write a CLAUDE.md for this project'),
  SlashCommand('memory', 'Edit memory files'),
  SlashCommand('agents', 'Manage subagents'),
  SlashCommand('mcp', 'Manage MCP servers'),
  SlashCommand('permissions', 'Manage tool permissions'),
  SlashCommand('status', 'Show version, model and account'),
  SlashCommand('help', 'Show help'),
  SlashCommand('exit', 'Exit Claude Code'),
];

/// How long a fetched "/" or "@" list is reused before asking the Mac again.

class PaletteResult {
  PaletteResult(this.text, this.sendNow);
  final String text;
  final bool sendNow;
}

class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.commands});

  final List<SlashCommand> commands;

  @override
  State<CommandPalette> createState() => CommandPaletteState();
}

class CommandPaletteState extends State<CommandPalette> {
  static const _prefsKey = 'custom_snippets_v1';
  final _search = TextEditingController();
  List<String> _snippets = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    setState(() {
      _snippets = raw == null
          ? ['git status', 'git diff --stat', 'ls -la']
          : List<String>.from(jsonDecode(raw) as List<Object?>);
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_snippets));
  }

  Future<void> _addOrEdit([int? index]) async {
    final ctl = TextEditingController(
      text: index == null ? '' : _snippets[index],
    );
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(index == null ? 'New snippet' : 'Edit snippet'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: const TextStyle(fontFamily: kMonoFont),
        ),
        actions: [
          if (index != null)
            TextButton(
              onPressed: () => Navigator.pop(c, '\u0000delete'),
              child: const Text('Delete'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (v == null) return;
    setState(() {
      if (v == '\u0000delete' && index != null) {
        _snippets.removeAt(index);
      } else if (v.isNotEmpty) {
        if (index == null) {
          _snippets.add(v);
        } else {
          _snippets[index] = v;
        }
      }
    });
    unawaited(_save());
  }

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    final q = _search.text.trim().toLowerCase();
    final cmds = rankCommands(widget.commands, q);
    final snips = _snippets
        .asMap()
        .entries
        .where((e) => e.value.toLowerCase().contains(q))
        .toList();

    Widget tile(String text, {VoidCallback? onEdit, String? about}) => ListTile(
      dense: true,
      title: Text(
        text,
        style: TextStyle(
          fontFamily: kMonoFont,
          fontFamilyFallback: kMonoFallback,
          color: theme.fg,
        ),
      ),
      subtitle: Text(
        about == null || about.isEmpty
            ? 'Tap to insert · long-press to send'
            : about,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: theme.muted, fontSize: 11),
      ),
      trailing: onEdit == null
          ? null
          : IconButton(
              icon: Icon(Icons.edit, size: 18, color: theme.muted),
              onPressed: onEdit,
            ),
      onTap: () => Navigator.pop(context, PaletteResult(text, false)),
      onLongPress: () => Navigator.pop(context, PaletteResult(text, true)),
    );

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search commands & snippets',
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  _header(theme, 'Commands and skills'),
                  for (final c in cmds)
                    tile('/${c.name}', about: c.description),
                  _header(
                    theme,
                    'My snippets',
                    action: IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: _addOrEdit,
                    ),
                  ),
                  for (final e in snips)
                    tile(e.value, onEdit: () => _addOrEdit(e.key)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeController theme, String text, {Widget? action}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text.toUpperCase(),
                style: TextStyle(
                  color: theme.muted,
                  fontSize: 11,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ?action,
          ],
        ),
      );
}
