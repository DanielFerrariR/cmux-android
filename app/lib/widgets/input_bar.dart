import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api/bridge_client.dart';
import '../app_state.dart';
import '../models/models.dart';
import '../theme.dart';
import 'command_palette.dart';
import 'composer.dart';
import 'extra_keys.dart';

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

  Future<void> _onExtraKey(ExtraKey k) async {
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
    final picked = await showModalBottomSheet<PaletteResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CommandPalette(
        commands: _commands?.isNotEmpty ?? false
            ? _commands!
            : fallbackCommands,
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
                  _commands ?? fallbackCommands,
                  _trigger!.query,
                ),
                files: rankFiles(_files ?? const [], _trigger!.query),
                loading: _loading.contains(_trigger!.kind),
                error: _listError[_trigger!.kind],
                onCommand: _pickCommand,
                onFile: _pickFile,
              )
            else if (online && _awaitingHuman)
              QuickReplies(
                onText: (t) => unawaited(_sendRaw(t)),
                onKey: (k) => unawaited(_sendKey(k)),
              ),
            IgnorePointer(
              ignoring: !online,
              child: Opacity(
                opacity: online ? 1 : 0.4,
                child: ExtraKeysBar(
                  ctrl: _ctrl,
                  ctrlLock: _ctrlLock,
                  alt: _alt,
                  altLock: _altLock,
                  onKey: (k) => unawaited(_onExtraKey(k)),
                ),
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
