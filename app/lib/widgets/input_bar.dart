import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/bridge_client.dart';
import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import 'composer.dart';

/// A key on the extra-keys bar. [key] is a `surface.send_key` name.
class _ExtraKey {
  const _ExtraKey(
    this.label, {
    this.key,
    this.modifier,
    this.tooltip,
    this.icon,
  });
  final String label;
  final IconData? icon; // drawn instead of a glyph the mono font renders small
  final String? key;
  final String? modifier; // ctrl | alt
  final String? tooltip;
}

const _keys = <_ExtraKey>[
  // First screen: interrupt, mode, then what answering a menu needs
  // (↑ ↓ ↵) and ^C; text-editing keys come after.
  _ExtraKey('Esc', key: 'escape'),
  _ExtraKey(
    '⇧Tab',
    key: 'shift+tab',
    tooltip: 'Shift+Tab (cycle Claude Code mode)',
  ),
  _ExtraKey('↑', key: 'up'),
  _ExtraKey('↓', key: 'down'),
  _ExtraKey('', key: 'enter', tooltip: 'Enter', icon: Icons.keyboard_return),
  _ExtraKey('^C', key: 'ctrl+c', tooltip: 'Ctrl+C'),
  _ExtraKey('Tab', key: 'tab'),
  _ExtraKey('Ctrl', modifier: 'ctrl'),
  _ExtraKey('Alt', modifier: 'alt'),
  _ExtraKey('←', key: 'left'),
  _ExtraKey('→', key: 'right'),
  _ExtraKey('^R', key: 'ctrl+r', tooltip: 'Ctrl+R'),
  _ExtraKey('^L', key: 'ctrl+l', tooltip: 'Ctrl+L'),
  _ExtraKey('^D', key: 'ctrl+d', tooltip: 'Ctrl+D'),
  _ExtraKey('^Z', key: 'ctrl+z', tooltip: 'Ctrl+Z'),
  _ExtraKey('Home', key: 'home'),
  _ExtraKey('End', key: 'end'),
  _ExtraKey('PgUp', key: 'pageup'),
  _ExtraKey('PgDn', key: 'pagedown'),
  _ExtraKey('⌫', key: 'backspace'),
  _ExtraKey('Del', key: 'delete'),
];

/// Claude Code's own commands, for when the Mac's list can't be fetched.
const _fallbackCommands = <SlashCommand>[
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
const _listFresh = Duration(seconds: 30);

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
  final _ctl = ComposerController();
  final _focus = FocusNode();

  bool _ctrl = false, _ctrlLock = false;
  bool _alt = false, _altLock = false;
  bool _sending = false;

  // "/" and "@" pickers
  ({PickerKind kind, int start, String query})? _trigger;
  List<SlashCommand>? _commands;
  List<String>? _files;
  final _fetchedAt = <PickerKind, DateTime>{};
  final _loading = <PickerKind>{};
  final _listError = <PickerKind, String>{};

  int _nextAttachment = 1;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _ctl.removeListener(_onControllerChanged);
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Pickers

  void _onControllerChanged() {
    _dropRemovedAttachments();
    final sel = _ctl.selection;
    final trigger = sel.isValid && sel.isCollapsed
        ? pickerTrigger(_ctl.text, sel.baseOffset)
        : null;
    if (trigger != _trigger) {
      setState(() => _trigger = trigger);
      if (trigger != null) _ensureList(trigger.kind);
    }
  }

  /// Fetches the "/" or "@" list unless a recent one is at hand.
  Future<void> _ensureList(PickerKind kind) async {
    final at = _fetchedAt[kind];
    if (_loading.contains(kind)) return;
    if (at != null && DateTime.now().difference(at) < _listFresh) return;
    setState(() => _loading.add(kind));
    try {
      final r = await _app.client.completions(
        widget.surfaceId,
        kind == PickerKind.commands ? 'commands' : 'files',
      );
      if (!mounted) return;
      setState(() {
        if (kind == PickerKind.commands) {
          _commands = [
            for (final c in (r['commands'] as List? ?? const []))
              SlashCommand.fromJson(c as Map),
          ];
        } else {
          _files = List<String>.from(r['files'] as List? ?? const []);
        }
        _fetchedAt[kind] = DateTime.now();
        _listError.remove(kind);
      });
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _listError[kind] = _oldBridge(e)
            ? _updateBridge
            : kind == PickerKind.files
            ? 'Can\'t list files: $e'
            : 'Can\'t list commands: $e',
      );
    } finally {
      if (mounted) setState(() => _loading.remove(kind));
    }
  }

  void _replaceTrigger(String insert) {
    final tr = _trigger;
    if (tr == null) return;
    final text = _ctl.text;
    final cursor = _ctl.selection.baseOffset;
    final next = text.substring(0, tr.start) + insert + text.substring(cursor);
    _ctl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: tr.start + insert.length),
    );
    _focus.requestFocus();
  }

  void _pickCommand(SlashCommand c) {
    HapticFeedback.selectionClick();
    _replaceTrigger('/${c.name} ');
  }

  void _pickFile(String f) {
    HapticFeedback.selectionClick();
    // A folder keeps the picker open to go deeper.
    _replaceTrigger(f.endsWith('/') ? '@$f' : '@$f ');
  }

  // ---------------------------------------------------------------------------
  // Attachments

  /// Forgets attachments whose token was deleted, and their file on the Mac.
  void _dropRemovedAttachments() {
    final gone = _ctl.attachments
        .where((a) => !a.sent && !_ctl.text.contains(a.token))
        .toList();
    if (gone.isEmpty) return;
    for (final a in gone) {
      _ctl.attachments.remove(a);
      if (a.path != null) _app.client.deleteUpload(a.path!).catchError((_) {});
    }
  }

  Future<void> _openAttachMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(c, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photos'),
              onTap: () => Navigator.pop(c, 'photos'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: const Text('Files'),
              onTap: () => Navigator.pop(c, 'files'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text(
                'Sent to your Mac and kept there for 30 days. The message '
                'gets the file\'s path, so Claude can open it.',
                style: TextStyle(color: CmuxTheme.of(c).muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    try {
      final picked = <(String, Future<List<int>> Function(), bool)>[];
      if (choice == 'files') {
        for (final f in await FilePicker.pickFiles()) {
          final ext = (f.extension ?? '').toLowerCase();
          picked.add((
            f.name,
            f.readAsBytes,
            const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'}.contains(ext),
          ));
        }
      } else {
        // Photos are scaled down: Claude reads images up to about this size.
        final picker = ImagePicker();
        final images = choice == 'camera'
            ? [
                ?await picker.pickImage(
                  source: ImageSource.camera,
                  maxWidth: 2048,
                  maxHeight: 2048,
                  imageQuality: 85,
                ),
              ]
            : await picker.pickMultiImage(
                maxWidth: 2048,
                maxHeight: 2048,
                imageQuality: 85,
                limit: 10,
              );
        for (final x in images) {
          picked.add((x.name, x.readAsBytes, true));
        }
      }
      for (final (name, read, image) in picked) {
        unawaited(_attach(name, read, image));
      }
      // The keyboard missed text set while the picker was in front, so
      // backspace wouldn't work: reconnect it to the field.
      if (picked.isNotEmpty && mounted) {
        _focus.unfocus();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      }
    } catch (e) {
      _snack('Couldn\'t attach: $e');
    }
  }

  /// Puts the attachment's token at the cursor and uploads it.
  Future<void> _attach(
    String name,
    Future<List<int>> Function() read,
    bool image,
  ) async {
    final a = Attachment(number: _nextAttachment++, name: name, image: image);
    _ctl.attachments.add(a);
    final text = _ctl.text;
    var at = _ctl.selection.isValid ? _ctl.selection.baseOffset : text.length;
    at = at.clamp(0, text.length);
    final before = at > 0 && text[at - 1] != ' ' && text[at - 1] != '\n'
        ? ' '
        : '';
    final insert = '$before${a.token} ';
    _ctl.value = TextEditingValue(
      text: text.substring(0, at) + insert + text.substring(at),
      selection: TextSelection.collapsed(offset: at + insert.length),
    );
    try {
      final bytes = await read();
      final r = await _app.client.upload(name, bytes);
      a.path = r['path'] as String;
      a.status = AttachmentStatus.ready;
      // Deleted while it was uploading: don't keep it on the Mac.
      if (!_ctl.attachments.contains(a)) {
        unawaited(_app.client.deleteUpload(a.path!).catchError((_) {}));
      }
    } catch (e) {
      a.status = AttachmentStatus.failed;
      _snack(_oldBridge(e) ? _updateBridge : 'Couldn\'t send $name: $e');
    }
    if (mounted) setState(() {});
    // Redraw the token in its new color.
    _ctl.refresh();
  }

  /// A bridge from before attachments and pickers answers 404.
  static bool _oldBridge(Object e) =>
      e is BridgeException && e.status == 404 && e.message == 'not found';

  static const _updateBridge =
      'Update the bridge on your Mac to use this: see Settings → Mac bridge.';

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  AppState get _app => AppStateScope.read(context);

  /// Runs [f] and says whether the Mac took it; a failure is shown.
  Future<bool> _guard(Future<void> Function() f, {String? failed}) async {
    try {
      await f();
      _app.noteInput(widget.surfaceId);
      widget.onSent?.call();
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(failed == null ? '$e' : '$failed: $e'),
            duration: const Duration(seconds: 3),
          ),
        );
      }
      return false;
    }
  }

  Future<bool> _sendKey(String key) =>
      _guard(() => _app.client.sendKey(widget.surfaceId, key));

  Future<bool> _sendRaw(String text) =>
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
    unawaited(HapticFeedback.selectionClick());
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
    final draft = _ctl.text;
    final pressEnter = enter ?? true;
    if (draft.isEmpty) {
      if (pressEnter) await _sendKey('enter');
      return;
    }
    if (_sending) return;
    final inDraft = _ctl.attachments.where((a) => draft.contains(a.token));
    if (inDraft.any((a) => a.status == AttachmentStatus.uploading)) {
      _snack('Still sending the attachments to the Mac…');
      return;
    }
    if (inDraft.any((a) => a.status == AttachmentStatus.failed)) {
      _snack('An attachment failed to send. Delete it and attach it again.');
      return;
    }
    final text = withPaths(draft, _ctl.attachments);
    setState(() => _sending = true);
    // The field is cleared only once the Mac has the message, so nothing
    // typed is lost to a dropped connection.
    final ok = await _guard(failed: 'Not sent', () async {
      // Pasted, an "@path" or a path isn't completed by Claude Code's
      // pickers on the way in.
      if (text.contains('\n') || text.contains('@') || inDraft.isNotEmpty) {
        await _app.client.paste(widget.surfaceId, text);
      } else {
        await _app.client.sendText(widget.surfaceId, text);
      }
    });
    // The text is in the terminal now, so the draft goes (unless more was
    // typed meanwhile) even if Enter then fails: sending it again would type
    // it twice.
    if (ok && mounted && _ctl.text == draft) {
      for (final a in _ctl.attachments) {
        a.sent = true;
      }
      _ctl.attachments.clear();
      _ctl.clear();
    }
    if (ok && pressEnter) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await _pressEnterAfterText();
    }
    if (!mounted) return;
    setState(() => _sending = false);
  }

  /// Presses Enter after a message's text went through; if that fails, the
  /// user can retry just the key.
  Future<void> _pressEnterAfterText() async {
    try {
      await _app.client.sendKey(widget.surfaceId, 'enter');
      _app.noteInput(widget.surfaceId);
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Text sent, but Enter failed: $e'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Press Enter',
            onPressed: () => _sendKey('enter'),
          ),
        ),
      );
    }
  }

  // A single typed char while Ctrl/Alt is armed becomes a chord.
  void _onChanged(String value) {
    if ((_ctrl || _alt) && value.length == 1) {
      _sendCharWithModifiers(value);
      _ctl.clear();
    }
  }

  Future<void> _openPalette() async {
    unawaited(_ensureList(PickerKind.commands));
    final picked = await showModalBottomSheet<_PaletteResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CommandPalette(
        commands: _commands?.isNotEmpty ?? false
            ? _commands!
            : _fallbackCommands,
      ),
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
    // Offline, nothing can be sent: keys and Send are off, typing still works.
    final online = AppStateScope.of(context).connected;
    return Material(
      color: theme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (online && _trigger != null)
              PickerPanel(
                kind: _trigger!.kind,
                commands: rankCommands(
                  _commands ?? _fallbackCommands,
                  _trigger!.query,
                ),
                files: rankFiles(_files ?? const [], _trigger!.query),
                loading: _loading.contains(_trigger!.kind),
                error: _listError[_trigger!.kind],
                onCommand: _pickCommand,
                onFile: _pickFile,
              )
            else if (online && _awaitingHuman)
              _quickReplies(theme),
            IgnorePointer(
              ignoring: !online,
              child: Opacity(
                opacity: online ? 1 : 0.4,
                child: _extraKeys(theme),
              ),
            ),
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
                      inputFormatters: [
                        TokenGuard(() => _ctl.attachments.map((a) => a.token)),
                      ],
                      minLines: 1,
                      maxLines: 5,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      style: TextStyle(
                        fontFamily: kMonoFont,
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 14,
                        color: theme.fg,
                      ),
                      cursorColor: theme.accent,
                      decoration: InputDecoration(
                        hintText: !online
                            ? 'Not connected'
                            : _ctrl
                            ? 'Ctrl + key…'
                            : _alt
                            ? 'Alt + key…'
                            : 'Message or command',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        suffixIcon: online
                            ? IconButton(
                                tooltip: 'Attach a photo or file',
                                icon: Icon(
                                  Icons.attach_file,
                                  size: 20,
                                  color: theme.muted,
                                ),
                                onPressed: _openAttachMenu,
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onLongPress: !online || _sending
                        ? null
                        : () {
                            HapticFeedback.mediumImpact();
                            _submit(enter: false);
                          },
                    child: _roundIcon(
                      theme,
                      Icons.send,
                      'Send + Enter (long-press: no Enter)',
                      _submit,
                      filled: true,
                      busy: _sending,
                      enabled: online,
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
          for (final k in _keys)
            _keyButton(
              theme,
              label: k.label,
              icon: k.icon,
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
              if (icon != null)
                Icon(
                  icon,
                  size: label.isEmpty ? 17 : 15,
                  color: active ? theme.accent : theme.fg,
                ),
              if (icon != null && label.isNotEmpty) const SizedBox(width: 4),
              if (label.isNotEmpty)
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
    bool enabled = true,
    String? label,
  }) {
    filled = filled && enabled;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? theme.accent : theme.surfaceHigh,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: busy || !enabled ? null : onTap,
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
                  : Icon(
                      icon,
                      size: 20,
                      color: filled
                          ? theme.bg
                          : (enabled ? theme.fg : theme.muted),
                    ),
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
  const _CommandPalette({required this.commands});

  final List<SlashCommand> commands;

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
