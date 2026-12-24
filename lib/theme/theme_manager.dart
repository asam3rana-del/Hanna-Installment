import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mirrors ThemeManager.kt — poori app ka ek hi palette (light ya dark).
/// Saari screens/widgets `ThemeManager.palette` se rang leti hain (Step 2 migration poori).
/// `AppColors` mein ab sirf `fade()` / `fadeDark()` helpers bache hain.
@immutable
class AppPalette {
  final Color bg, cardWhite, navy, teal, red, textDark, textMuted, border, amber, fieldFill;
  // AppColors se migrate hue extra rang. `navyInk` = navy jab text/icon/border ke tor par use ho (dark mode mein saaf dikhe);
  // `navy` sirf header/button jaisi surfaces ke liye.
  final Color navyInk, navyLight, tealDark, redDark, blue, orange, purple;
  final Color headerSubtitleColor, headerBadgeOverlay, savedHighlightBg;

  // Flat-minimal design system: har category ka soft "chip" background + matching icon/text rang.
  final Color flatPurpleBg, flatPurpleFg, flatCoralBg, flatCoralFg, flatBlueBg, flatBlueFg;
  final Color flatPinkBg, flatPinkFg, flatTealBg, flatTealFg, flatAmberBg, flatAmberFg;

  /// Executive design: sunehra accent (icon badges, header ki patli line, ahem numbers) — app icon jaisa.
  final Color gold, goldLight;

  const AppPalette({
    required this.bg, required this.cardWhite, required this.navy, required this.teal, required this.red,
    required this.textDark, required this.textMuted, required this.border, required this.amber,
    required this.fieldFill, required this.headerSubtitleColor, required this.headerBadgeOverlay,
    required this.savedHighlightBg,
    required this.navyInk, required this.navyLight, required this.tealDark, required this.redDark,
    required this.blue, required this.orange, required this.purple,
    required this.flatPurpleBg, required this.flatPurpleFg, required this.flatCoralBg, required this.flatCoralFg,
    required this.flatBlueBg, required this.flatBlueFg, required this.flatPinkBg, required this.flatPinkFg,
    required this.flatTealBg, required this.flatTealFg, required this.flatAmberBg, required this.flatAmberFg,
    this.gold = const Color(0xFFC9A24B), this.goldLight = const Color(0xFFF1DFA8),
  });
}

class ThemeManager {
  ThemeManager._();

  static const _keyDarkMode = 'dark_mode';

  // Executive palette (Dec 2026, user ne chuna): gehra navy + sunehra — raseed (PDF / WhatsApp) ke saath ek jaisa.
  // Pehle purple "Khatabook" rang tha. Rangon ke NAAM wahi (navy / teal / gold...), sirf qeemat badli — saari screens
  // khud naye rang le leti hain.
  static const light = AppPalette(
    bg: Color(0xFFF4F5F9), cardWhite: Color(0xFFFFFFFF), navy: Color(0xFF0D1B4B), teal: Color(0xFF0F8A6B),
    red: Color(0xFFD64545), textDark: Color(0xFF1F2430), textMuted: Color(0xFF6B7186), border: Color(0xFFE3E6EE),
    amber: Color(0xFFD97706), fieldFill: Color(0xFFF4F5F9), headerSubtitleColor: Color(0xFFF3E7C0),
    headerBadgeOverlay: Color(0x26FFFFFF), savedHighlightBg: Color(0xFFECF7F3),
    navyInk: Color(0xFF0D1B4B), navyLight: Color(0xFF16285F), tealDark: Color(0xFF0F6B53), redDark: Color(0xFFB42318),
    blue: Color(0xFF2F6FDB), orange: Color(0xFFE08A00), purple: Color(0xFF6D5BD0),
    flatPurpleBg: Color(0xFFE8EBF7), flatPurpleFg: Color(0xFF0D1B4B),
    flatCoralBg: Color(0xFFFDF0EE), flatCoralFg: Color(0xFFB42318),
    flatBlueBg: Color(0xFFE6EEFC), flatBlueFg: Color(0xFF1D4FB0),
    flatPinkBg: Color(0xFFFBEAF0), flatPinkFg: Color(0xFF993556),
    flatTealBg: Color(0xFFECF7F3), flatTealFg: Color(0xFF0F6B53),
    flatAmberBg: Color(0xFFFBF3DC), flatAmberFg: Color(0xFF8A5A00),
    gold: Color(0xFFC9A227), goldLight: Color(0xFFF3E7C0),
  );

  static const dark = AppPalette(
    bg: Color(0xFF0A0F1F), cardWhite: Color(0xFF141B31), navy: Color(0xFF0D1B4B), teal: Color(0xFF2BB894),
    red: Color(0xFFF0666B), textDark: Color(0xFFEEF0F7), textMuted: Color(0xFF9AA2BA), border: Color(0xFF263052),
    amber: Color(0xFFFF9E33), fieldFill: Color(0xFF111830), headerSubtitleColor: Color(0xFFF3E7C0),
    headerBadgeOverlay: Color(0x26FFFFFF), savedHighlightBg: Color(0xFF12332B),
    navyInk: Color(0xFFC9D3F2), navyLight: Color(0xFF1C2A5C), tealDark: Color(0xFF1F9E7E), redDark: Color(0xFFD9575C),
    blue: Color(0xFF60A5FA), orange: Color(0xFFFFB44D), purple: Color(0xFFA78BFA),
    flatPurpleBg: Color(0xFF1E2A55), flatPurpleFg: Color(0xFFC9D3F2),
    flatCoralBg: Color(0xFF5A1E1A), flatCoralFg: Color(0xFFF6C4BD),
    flatBlueBg: Color(0xFF0E3A78), flatBlueFg: Color(0xFFBAD3F8),
    flatPinkBg: Color(0xFF72243E), flatPinkFg: Color(0xFFF4C0D1),
    flatTealBg: Color(0xFF0A4A3A), flatTealFg: Color(0xFF8FE7C9),
    flatAmberBg: Color(0xFF5C3A05), flatAmberFg: Color(0xFFFFC26A),
    gold: Color(0xFFD9B565), goldLight: Color(0xFFF3E7C0),
  );

  /// MaterialApp is par listen karta hai — toggle par poori app dobara banti hai.
  static final ValueNotifier<bool> isDark = ValueNotifier<bool>(false);

  static AppPalette get palette => isDark.value ? dark : light;

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    isDark.value = p.getBool(_keyDarkMode) ?? false;
  }

  static Future<void> setDarkMode(bool enabled) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyDarkMode, enabled);
    isDark.value = enabled;
  }

  /// Current setting ulat kar naya value wapas deta hai.
  static Future<bool> toggleDarkMode() async {
    final v = !isDark.value;
    await setDarkMode(v);
    return v;
  }
}
