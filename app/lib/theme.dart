import 'dart:convert';

// The markdown renderer is built on package:flutter/material.dart, so the app uses it too.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/models.dart';

const kMonoFont = 'JetBrainsMono';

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

  Future<void> loadCached() async {
    final prefs = await SharedPreferences.getInstance();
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

  Color get bg => _theme.background;
  Color get fg => _theme.foreground;
  Color get accent => _theme.cursor;
  bool get isDark => bg.computeLuminance() < 0.4;

  /// Slightly lifted surface (sidebar cards, bars).
  Color get surface => Color.lerp(bg, fg, isDark ? 0.07 : 0.05)!;
  Color get surfaceHigh => Color.lerp(bg, fg, isDark ? 0.13 : 0.09)!;
  Color get muted => Color.lerp(fg, bg, 0.45)!;
  Color get divider => Color.lerp(bg, fg, 0.16)!;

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
