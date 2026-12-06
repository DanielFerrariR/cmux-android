import 'dart:convert';

// Flutter 3.47 deprecated package:flutter/material.dart for package:material_ui,
// but the markdown renderer (flutter_markdown_plus) still takes Flutter's own
// Material types (ThemeData, TextTheme…), which are different classes from
// material_ui's and don't mix. The app stays on Flutter's Material, with the
// deprecation silenced at each import, until that package moves.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/models.dart';

const kMonoFont = 'JetBrainsMono';

/// Symbols JetBrains Mono lacks (Claude Code's ⏵ ⏺ ⎿ ✻ …). On the Mac,
/// macOS fills these in from its system fonts; the phone bundles Noto's
/// symbol fonts (trimmed to the symbol blocks) to do the same.
/// Claude's orange, used for the Claude mark on agent tabs as cmux does.
const kClaudeOrange = Color(0xFFD97757);

const kMonoFallback = ['NotoSansSymbols2', 'NotoSansSymbols'];

/// Holds the live cmux theme and turns it into the app's ThemeData.
///
/// Every terminal replay and every bridge `theme` event feeds [update]; when the
/// colors differ from what we show, the whole app re-themes. The last theme is
/// cached so the app opens in your colors before it connects.
class ThemeController extends ChangeNotifier {
  TerminalTheme _theme = TerminalTheme.fallback;
  String _signature = '';
  Map<String, dynamic>? _rawJson;

  TerminalTheme get terminal => _theme;

  static const _prefsKey = 'cached_theme_v1';
  static const _appearanceKey = 'cached_appearance_v1';

  SidebarAppearance _appearance = const SidebarAppearance();

  /// Applies cmux's sidebar colors (from /state).
  void setAppearance(SidebarAppearance a) {
    if (a.signature == _appearance.signature) return;
    _appearance = a;
    notifyListeners();
    SharedPreferences.getInstance().then(
      (p) => p.setString(_appearanceKey, jsonEncode(a.toJson())),
    );
  }

  Future<void> loadCached() async {
    final prefs = await SharedPreferences.getInstance();
    final rawAppearance = prefs.getString(_appearanceKey);
    if (rawAppearance != null) {
      try {
        _appearance = SidebarAppearance.fromJson(jsonDecode(rawAppearance));
      } catch (_) {}
    }
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    try {
      final t = TerminalTheme.fromJson(jsonDecode(raw));
      if (t != null) {
        _theme = t;
        _signature = t.signature;
      }
    } catch (_) {}
  }

  void updateFromJson(Object? json) {
    final t = TerminalTheme.fromJson(json);
    if (t == null) return;
    if (json is Map) _rawJson = json.cast<String, dynamic>();
    update(t);
  }

  void update(TerminalTheme t) {
    if (t.signature == _signature) return;
    _theme = t;
    _signature = t.signature;
    notifyListeners();
    _persist();
  }

  Future<void> _persist() async {
    final json =
        _rawJson ??
        {
          'background': _hex(_theme.background),
          'foreground': _hex(_theme.foreground),
          'cursor': _hex(_theme.cursor),
          'cursorText': _hex(_theme.cursorText),
          'palette': _theme.palette.map(_hex).toList(),
        };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(json));
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  // Derived UI colors -----------------------------------------------------------

  // cmux applies the terminal theme only inside terminals. The app chrome
  // (bars, sidebar text, buttons) stays neutral on the theme's background, and
  // the theme color only marks the selected workspace.

  Color get bg => _theme.background;
  bool get isDark => bg.computeLuminance() < 0.4;
  Color get _ink => isDark ? Colors.white : Colors.black;

  /// Neutral chrome text and controls.
  Color get fg => isDark ? const Color(0xFFEDEDED) : const Color(0xFF1C1C1E);
  Color get accent => fg;
  Color get muted => isDark ? const Color(0xFF98989F) : const Color(0xFF6E6E73);

  /// Text that mirrors terminal content (the chat view).
  Color get termFg => _theme.foreground;

  /// cmux's app accent: the tab bar's unread dot, and what the colors below
  /// fall back to. Unset, it is cmux blue.
  Color get cmuxAccent =>
      _appearance.accent ??
      (isDark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF));

  /// The selected workspace fill: cmux's Selection Highlight, exactly.
  Color get highlight => _appearance.selection ?? cmuxAccent;
  Color get onHighlight => _onColor(highlight);

  /// Unread badges and dots: cmux's Notification Badge color.
  Color get attention => _appearance.badge ?? cmuxAccent;
  Color get onAttention => _onColor(attention);

  /// Ring around a pane that needs you, and its flash: cmux's Pane Flash
  /// color.
  Color get flash => _appearance.flash ?? cmuxAccent;
  Color get success =>
      isDark ? const Color(0xFF30D158) : const Color(0xFF34C759);
  Color get danger =>
      isDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
  Color get warning =>
      isDark ? const Color(0xFFFF9F0A) : const Color(0xFFFF9500);

  /// Slightly lifted surface (sidebar cards, bars).
  Color get surface => Color.lerp(bg, _ink, isDark ? 0.06 : 0.04)!;
  Color get surfaceHigh => Color.lerp(bg, _ink, isDark ? 0.11 : 0.08)!;
  Color get divider => Color.lerp(bg, _ink, isDark ? 0.14 : 0.12)!;

  /// Claude Code's own color for inline code and links. It's fixed by Claude
  /// Code, not taken from the terminal palette.
  Color get claudeCode =>
      isDark ? const Color(0xFFB1B9F9) : const Color(0xFF5769F7);

  /// ANSI colors from the palette, with fallbacks.
  Color get red => _theme.paletteAt(1, const Color(0xFFE5534B));
  Color get green => _theme.paletteAt(2, const Color(0xFF57AB5A));
  Color get yellow => _theme.paletteAt(3, const Color(0xFFC69026));
  Color get blue => _theme.paletteAt(4, const Color(0xFF539BF5));

  ThemeData get themeData {
    final scheme = ColorScheme(
      brightness: isDark ? Brightness.dark : Brightness.light,
      primary: accent,
      onPrimary: _onColor(accent),
      secondary: accent,
      onSecondary: _onColor(accent),
      error: red,
      onError: _onColor(red),
      surface: bg,
      onSurface: fg,
      surfaceContainerLowest: bg,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: surfaceHigh,
      outline: divider,
      outlineVariant: divider,
    );
    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: fg,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      drawerTheme: DrawerThemeData(backgroundColor: bg),
      dividerColor: divider,
      textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: accent),
        ),
        hintStyle: TextStyle(color: muted),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: TextStyle(color: fg),
        actionTextColor: accent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
      ),
      dialogTheme: DialogThemeData(backgroundColor: surface),
      popupMenuTheme: PopupMenuThemeData(color: surfaceHigh),
    );
  }

  static Color _onColor(Color c) =>
      c.computeLuminance() > 0.45 ? Colors.black : Colors.white;
}

/// Gives widgets access to the ThemeController.
class CmuxTheme extends InheritedNotifier<ThemeController> {
  const CmuxTheme({
    super.key,
    required ThemeController controller,
    required super.child,
  }) : super(notifier: controller);

  static ThemeController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CmuxTheme>()!.notifier!;
}
