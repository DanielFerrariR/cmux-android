import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A key on the extra-keys bar. [key] is a `surface.send_key` name.
class ExtraKey {
  const ExtraKey(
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

const extraKeys = <ExtraKey>[
  // First screen: interrupt, mode, then what answering a menu needs
  // (↑ ↓ ↵) and ^C; text-editing keys come after.
  ExtraKey('Esc', key: 'escape'),
  ExtraKey(
    '⇧Tab',
    key: 'shift+tab',
    tooltip: 'Shift+Tab (cycle Claude Code mode)',
  ),
  ExtraKey('↑', key: 'up'),
  ExtraKey('↓', key: 'down'),
  ExtraKey('', key: 'enter', tooltip: 'Enter', icon: Icons.keyboard_return),
  ExtraKey('^C', key: 'ctrl+c', tooltip: 'Ctrl+C'),
  ExtraKey('Tab', key: 'tab'),
  ExtraKey('Ctrl', modifier: 'ctrl'),
  ExtraKey('Alt', modifier: 'alt'),
  ExtraKey('←', key: 'left'),
  ExtraKey('→', key: 'right'),
  ExtraKey('^R', key: 'ctrl+r', tooltip: 'Ctrl+R'),
  ExtraKey('^L', key: 'ctrl+l', tooltip: 'Ctrl+L'),
  ExtraKey('^D', key: 'ctrl+d', tooltip: 'Ctrl+D'),
  ExtraKey('^Z', key: 'ctrl+z', tooltip: 'Ctrl+Z'),
  ExtraKey('Home', key: 'home'),
  ExtraKey('End', key: 'end'),
  ExtraKey('PgUp', key: 'pageup'),
  ExtraKey('PgDn', key: 'pagedown'),
  ExtraKey('⌫', key: 'backspace'),
  ExtraKey('Del', key: 'delete'),
];

/// Claude Code's own commands, for when the Mac's list can't be fetched.

/// The scrollable row of terminal keys above the compose box. Ctrl and Alt
/// are sticky: one tap holds them for the next key, two taps lock them.
class ExtraKeysBar extends StatelessWidget {
  const ExtraKeysBar({
    super.key,
    required this.ctrl,
    required this.ctrlLock,
    required this.alt,
    required this.altLock,
    required this.onKey,
  });

  final bool ctrl, ctrlLock, alt, altLock;
  final void Function(ExtraKey key) onKey;

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        children: [
          for (final k in extraKeys)
            _keyButton(
              theme,
              label: k.label,
              icon: k.icon,
              active:
                  (k.modifier == 'ctrl' && ctrl) ||
                  (k.modifier == 'alt' && alt),
              locked:
                  (k.modifier == 'ctrl' && ctrlLock) ||
                  (k.modifier == 'alt' && altLock),
              onTap: () => onKey(k),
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
}

/// One-tap answers for when Claude waits on a menu or a yes/no question.
class QuickReplies extends StatelessWidget {
  const QuickReplies({super.key, required this.onText, required this.onKey});

  /// Types text into the terminal.
  final void Function(String text) onText;

  /// Presses a `surface.send_key` key.
  final void Function(String key) onKey;

  @override
  Widget build(BuildContext context) {
    final theme = CmuxTheme.of(context);
    final replies = <(String, void Function())>[
      ('1', () => onText('1')),
      ('2', () => onText('2')),
      ('3', () => onText('3')),
      ('y', () => onText('y')),
      ('n', () => onText('n')),
      ('Enter', () => onKey('enter')),
      ('Esc', () => onKey('escape')),
      ('⇧Tab', () => onKey('shift+tab')),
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
}
