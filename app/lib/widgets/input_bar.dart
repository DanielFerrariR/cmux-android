import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';

/// A key on the extra-keys bar. [key] is a `surface.send_key` name.
class _ExtraKey {
  const _ExtraKey(this.label, {this.key, this.modifier, this.tooltip});
  final String label;
  final String? key;
  final String? modifier; // ctrl | alt
  final String? tooltip;
}

const _keys = <_ExtraKey>[
  _ExtraKey('Esc', key: 'escape'),
  _ExtraKey('Tab', key: 'tab'),
  _ExtraKey(
    '⇧Tab',
    key: 'shift+tab',
    tooltip: 'Shift+Tab (cycle Claude Code mode)',
  ),
  _ExtraKey('Ctrl', modifier: 'ctrl'),
  _ExtraKey('Alt', modifier: 'alt'),
  _ExtraKey('↑', key: 'up'),
  _ExtraKey('↓', key: 'down'),
  _ExtraKey('←', key: 'left'),
  _ExtraKey('→', key: 'right'),
  _ExtraKey('^C', key: 'ctrl+c', tooltip: 'Ctrl+C'),
  _ExtraKey('^D', key: 'ctrl+d', tooltip: 'Ctrl+D'),
  _ExtraKey('^Z', key: 'ctrl+z', tooltip: 'Ctrl+Z'),
  _ExtraKey('^L', key: 'ctrl+l', tooltip: 'Ctrl+L'),
  _ExtraKey('^R', key: 'ctrl+r', tooltip: 'Ctrl+R'),
  _ExtraKey('Home', key: 'home'),
  _ExtraKey('End', key: 'end'),
  _ExtraKey('PgUp', key: 'pageup'),
  _ExtraKey('PgDn', key: 'pagedown'),
  _ExtraKey('⌫', key: 'backspace'),
  _ExtraKey('Del', key: 'delete'),
  _ExtraKey('↵', key: 'enter', tooltip: 'Enter'),
];

/// Built-in slash commands for coding agents (Claude Code, Codex...).
const _builtinCommands = <String>[
  '/clear',
  '/compact',
  '/model',
  '/resume',
  '/review',
  '/cost',
  '/context',
  '/init',
  '/memory',
  '/agents',
  '/mcp',
  '/permissions',
  '/status',
  '/help',
  '/exit',
];

class InputBar extends StatefulWidget {
  const InputBar({
    super.key,
    required this.surfaceId,
    this.agent,
    this.inputState,
    this.onSent,
  });

  final String surfaceId;
  final TerminalAgentInfo? agent;
  final Map<String, dynamic>? inputState;
  final VoidCallback? onSent;

  @override
  State<InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<InputBar> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();

  bool _ctrl = false, _ctrlLock = false;
  bool _alt = false, _altLock = false;
  bool _direct = false; // each keystroke goes straight to the terminal
  bool _autoEnter = true;
  String _lastDirect = '';
  bool _sending = false;

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  AppState get _app => AppStateScope.read(context);

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
      _app.noteInput(widget.surfaceId);
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), duration: const Duration(seconds: 2)),
      );
    }
  }

  Future<void> _sendKey(String key) =>
      _guard(() => _app.client.sendKey(widget.surfaceId, key));

  Future<void> _sendRaw(String text) =>
      _guard(() => _app.client.sendText(widget.surfaceId, text));

  void _clearModifiers() {
    setState(() {
      if (!_ctrlLock) _ctrl = false;
      if (!_altLock) _alt = false;
    });
  }

  /// Sends one character honoring the sticky Ctrl/Alt modifiers.
  Future<void> _sendCharWithModifiers(String ch) async {
    if (_ctrl) {
      await _sendKey('ctrl+${ch.toLowerCase()}');
    } else if (_alt) {
      // cmux's alt+ chord drops the ESC prefix; send the Meta sequence directly.
      await _sendRaw('\x1b$ch');
    } else {
      await _sendRaw(ch);
    }
    _clearModifiers();
  }

  Future<void> _onExtraKey(_ExtraKey k) async {
    HapticFeedback.selectionClick();
    if (k.modifier == 'ctrl') {
      setState(() {
        if (_ctrl && !_ctrlLock) {
          _ctrlLock = true; // double tap locks
        } else if (_ctrl) {
          _ctrl = false;
          _ctrlLock = false;
        } else {
          _ctrl = true;
        }
      });
      return;
    }
    if (k.modifier == 'alt') {
      setState(() {
        if (_alt && !_altLock) {
          _altLock = true;
        } else if (_alt) {
          _alt = false;
          _altLock = false;
        } else {
          _alt = true;
        }
      });
      return;
    }
    if (k.key != null) {
      var key = k.key!;
      if (_ctrl && !key.contains('+')) key = 'ctrl+$key';
      if (_alt && !key.contains('+')) key = 'alt+$key';
      await _sendKey(key);
    }
    _clearModifiers();
  }

  Future<void> _submit({bool? enter}) async {
    final text = _ctl.text;
    final pressEnter = enter ?? _autoEnter;
    if (text.isEmpty) {
      if (pressEnter) await _sendKey('enter');
      return;
    }
    if (_sending) return;
    setState(() => _sending = true);
    await _guard(() async {
      if (text.contains('\n')) {
        await _app.client.paste(widget.surfaceId, text);
      } else {
        await _app.client.sendText(widget.surfaceId, text);
      }
      if (pressEnter) {
        await Future.delayed(const Duration(milliseconds: 60));
        await _app.client.sendKey(widget.surfaceId, 'enter');
      }
    });
    if (mounted) {
      setState(() => _sending = false);
      _ctl.clear();
    }
  }

  // Compose-mode: a single typed char while Ctrl/Alt is armed becomes a chord.
  // Direct-mode: every change is forwarded immediately.
  void _onChanged(String value) {
    if (_direct) {
      final prev = _lastDirect;
      if (value.length > prev.length && value.startsWith(prev)) {
        final added = value.substring(prev.length);
        if ((_ctrl || _alt) && added.length == 1) {
          _sendCharWithModifiers(added);
        } else {
          _sendRaw(added.replaceAll('\n', '\r'));
        }
      } else if (value.length < prev.length && prev.startsWith(value)) {
        for (var i = 0; i < prev.length - value.length; i++) {
          _sendKey('backspace');
        }
      } else if (value != prev) {
        // Autocorrect replaced a word: erase what we sent and resend.
        for (var i = 0; i < prev.length; i++) {
          _sendKey('backspace');
        }
        _sendRaw(value);
      }
      _lastDirect = value;
      if (value.length > 200) {
        _ctl.clear();
        _lastDirect = '';
      }
      return;
    }
    if ((_ctrl || _alt) && value.length == 1) {
      _sendCharWithModifiers(value);
      _ctl.clear();
    }
  }

  void _toggleDirect() {
    setState(() {
      _direct = !_direct;
      _ctl.clear();
      _lastDirect = '';
    });
    _focus.requestFocus();
  }

  Future<void> _openPalette() async {
    final picked = await showModalBottomSheet<_PaletteResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _CommandPalette(),
    );
    if (picked == null) return;
    if (picked.sendNow) {
      _ctl.text = picked.text;
      await _submit(enter: true);
    } else {
      _ctl.text = picked.text.endsWith(' ') || picked.text.startsWith('/')
          ? '${picked.text} '
          : picked.text;
      _ctl.selection = TextSelection.collapsed(offset: _ctl.text.length);
      _focus.requestFocus();
    }
  }

  bool get _awaitingHuman {
    final s = widget.inputState;
    if (s == null) return widget.agent?.needsInput ?? false;
    return s['state'] == 'dialog' ||
        s['waiting_on_human'] == true ||
        s['lifecycle'] == 'needsInput';
  }

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    return Material(
      color: theme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_awaitingHuman) _quickReplies(theme),
            _extraKeys(theme),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _roundIcon(
                    theme,
                    Icons.terminal,
                    'Commands',
                    _openPalette,
                    label: '/',
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _ctl,
                      focusNode: _focus,
                      onChanged: _onChanged,
                      minLines: 1,
                      maxLines: _direct ? 1 : 5,
                      autocorrect: !_direct,
                      enableSuggestions: !_direct,
                      keyboardType: _direct
                          ? TextInputType.visiblePassword
                          : TextInputType.multiline,
                      textInputAction: _direct
                          ? TextInputAction.send
                          : TextInputAction.newline,
                      onSubmitted: _direct ? (_) => _sendKey('enter') : null,
                      style: TextStyle(
                        fontFamily: kMonoFont,
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 14,
                        color: theme.fg,
                      ),
                      cursorColor: theme.accent,
                      decoration: InputDecoration(
                        hintText: _direct
                            ? 'Direct typing: keys go straight through'
                            : (_ctrl
                                  ? 'Ctrl + key…'
                                  : _alt
                                  ? 'Alt + key…'
                                  : 'Message or command'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (!_direct)
                    GestureDetector(
                      onLongPress: () {
                        HapticFeedback.mediumImpact();
                        _submit(enter: !_autoEnter);
                      },
                      child: _roundIcon(
                        theme,
                        _autoEnter ? Icons.send : Icons.keyboard_tab,
                        _autoEnter
                            ? 'Send + Enter (long-press: no Enter)'
                            : 'Type without Enter (long-press: + Enter)',
                        () => _submit(),
                        filled: true,
                        busy: _sending,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickReplies(ThemeController theme) {
    final replies = <(String, Future<void> Function())>[
      ('1', () => _sendRaw('1')),
      ('2', () => _sendRaw('2')),
      ('3', () => _sendRaw('3')),
      ('y', () => _sendRaw('y')),
      ('n', () => _sendRaw('n')),
      ('Enter', () => _sendKey('enter')),
      ('Esc', () => _sendKey('escape')),
      ('⇧Tab', () => _sendKey('shift+tab')),
    ];
    return Container(
      height: 40,
      color: theme.flash.withValues(alpha: 0.12),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(Icons.front_hand, size: 16, color: theme.flash),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final r in replies)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 6,
                    ),
                    child: ActionChip(
                      label: Text(
                        r.$1,
                        style: TextStyle(
                          fontFamily: kMonoFont,
                          fontFamilyFallback: kMonoFallback,
                          color: theme.fg,
                          fontSize: 13,
                        ),
                      ),
                      backgroundColor: theme.surfaceHigh,
                      side: BorderSide(
                        color: theme.accent.withValues(alpha: 0.6),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        r.$2();
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _extraKeys(ThemeController theme) {
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        children: [
          _keyButton(
            theme,
            label: _direct ? 'Direct' : 'Compose',
            active: _direct,
            onTap: _toggleDirect,
            icon: _direct ? Icons.keyboard : Icons.edit_note,
          ),
          _keyButton(
            theme,
            label: _autoEnter ? 'Auto ↵' : 'No ↵',
            active: _autoEnter,
            onTap: () => setState(() => _autoEnter = !_autoEnter),
          ),
          for (final k in _keys)
            _keyButton(
              theme,
              label: k.label,
              active:
                  (k.modifier == 'ctrl' && _ctrl) ||
                  (k.modifier == 'alt' && _alt),
              locked:
                  (k.modifier == 'ctrl' && _ctrlLock) ||
                  (k.modifier == 'alt' && _altLock),
              onTap: () => _onExtraKey(k),
              tooltip: k.tooltip,
            ),
        ],
      ),
    );
  }

  Widget _keyButton(
    ThemeController theme, {
    required String label,
    required VoidCallback onTap,
    bool active = false,
    bool locked = false,
    String? tooltip,
    IconData? icon,
  }) {
    final child = Material(
      color: active
          ? theme.accent.withValues(alpha: locked ? 0.45 : 0.25)
          : theme.surfaceHigh,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? theme.accent : theme.divider,
              width: locked ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: active ? theme.accent : theme.fg),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: kMonoFont,
                  fontFamilyFallback: kMonoFallback,
                  fontSize: 13,
                  color: active ? theme.accent : theme.fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: tooltip == null ? child : Tooltip(message: tooltip, child: child),
    );
  }

  Widget _roundIcon(
    ThemeController theme,
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    bool filled = false,
    bool busy = false,
    String? label,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? theme.accent : theme.surfaceHigh,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: busy ? null : onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: filled ? theme.bg : theme.accent,
                      ),
                    )
                  : label != null
                  ? Text(
                      label,
                      style: TextStyle(
                        fontFamily: kMonoFont,
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: theme.accent,
                      ),
                    )
                  : Icon(icon, size: 20, color: filled ? theme.bg : theme.fg),
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Command palette
// -----------------------------------------------------------------------------

class _PaletteResult {
  _PaletteResult(this.text, this.sendNow);
  final String text;
  final bool sendNow;
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette();

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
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
          : List<String>.from(jsonDecode(raw));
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
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    final q = _search.text.trim().toLowerCase();
    final cmds = _builtinCommands.where((c) => c.contains(q)).toList();
    final snips = _snippets
        .asMap()
        .entries
        .where((e) => e.value.toLowerCase().contains(q))
        .toList();

    Widget tile(String text, {VoidCallback? onEdit}) => ListTile(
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
        'Tap to insert · long-press to send',
        style: TextStyle(color: theme.muted, fontSize: 11),
      ),
      trailing: onEdit == null
          ? null
          : IconButton(
              icon: Icon(Icons.edit, size: 18, color: theme.muted),
              onPressed: onEdit,
            ),
      onTap: () => Navigator.pop(context, _PaletteResult(text, false)),
      onLongPress: () => Navigator.pop(context, _PaletteResult(text, true)),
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
                  _header(theme, 'Agent slash commands'),
                  for (final c in cmds) tile(c),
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
