import 'package:flutter/material.dart';

import '../../domain/models/mobile_config.dart';

/// Visual tokens for the soft keyboard across all 4 theme presets.
class KeyboardPalette {
  const KeyboardPalette({
    required this.background,
    required this.barBackground,
    required this.keyBackground,
    required this.actionKeyBackground,
    required this.accent,
    required this.accentText,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.shadow,
    required this.popupBackground,
  });

  final Color background;
  final Color barBackground;
  final Color keyBackground;
  final Color actionKeyBackground;
  final Color accent;
  final Color accentText;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color shadow;
  final Color popupBackground;

  static KeyboardPalette resolve(
    CandidateThemePreset preset,
    Brightness brightness,
  ) {
    final isDark = brightness == Brightness.dark;
    switch (preset) {
      case CandidateThemePreset.systemVibrancy:
        if (isDark) {
          return KeyboardPalette(
            background: const Color(0xFF1C1E22),
            barBackground: const Color(0xFF25282E),
            keyBackground: const Color(0xFF3A3E46),
            actionKeyBackground: const Color(0xFF2B2E35),
            accent: const Color(0xFF4C8DFF),
            accentText: Colors.white,
            textPrimary: const Color(0xFFF3F5F8),
            textSecondary: const Color(0xFFA0A7B4),
            border: Colors.white.withOpacity(0.10),
            shadow: Colors.black.withOpacity(0.35),
            popupBackground: const Color(0xFF4C525C),
          );
        }
        return KeyboardPalette(
          background: const Color(0xFFD6DAE2),
          barBackground: const Color(0xFFECEFF4),
          keyBackground: Colors.white,
          actionKeyBackground: const Color(0xFFBDC4D0),
          accent: const Color(0xFF2563EB),
          accentText: Colors.white,
          textPrimary: const Color(0xFF141820),
          textSecondary: const Color(0xFF5A6374),
          border: Colors.black.withOpacity(0.08),
          shadow: Colors.black.withOpacity(0.14),
          popupBackground: Colors.white,
        );

      case CandidateThemePreset.sogouBlue:
        return KeyboardPalette(
          background: const Color(0xFFE7EFFA),
          barBackground: const Color(0xFFF5F9FF),
          keyBackground: Colors.white,
          actionKeyBackground: const Color(0xFFCEDCF0),
          accent: const Color(0xFF0A6CFF),
          accentText: Colors.white,
          textPrimary: const Color(0xFF0F213A),
          textSecondary: const Color(0xFF4D6A91),
          border: const Color(0xFF0A6CFF).withOpacity(0.14),
          shadow: const Color(0xFF0A6CFF).withOpacity(0.12),
          popupBackground: const Color(0xFFFFFFFF),
        );

      case CandidateThemePreset.inkDark:
        return KeyboardPalette(
          background: const Color(0xFF0F1115),
          barBackground: const Color(0xFF171A21),
          keyBackground: const Color(0xFF252932),
          actionKeyBackground: const Color(0xFF1D2028),
          accent: const Color(0xFF38BDF8),
          accentText: const Color(0xFF06131E),
          textPrimary: const Color(0xFFF8FAFC),
          textSecondary: const Color(0xFF94A3B8),
          border: Colors.white.withOpacity(0.10),
          shadow: Colors.black.withOpacity(0.45),
          popupBackground: const Color(0xFF323846),
        );

      case CandidateThemePreset.warmPaper:
        return KeyboardPalette(
          background: const Color(0xFFEBE4D8),
          barBackground: const Color(0xFFF7F2E8),
          keyBackground: const Color(0xFFFFFCF5),
          actionKeyBackground: const Color(0xFFD8CEBC),
          accent: const Color(0xFFB45309),
          accentText: Colors.white,
          textPrimary: const Color(0xFF2C2217),
          textSecondary: const Color(0xFF6E5D4A),
          border: const Color(0xFF8B7355).withOpacity(0.18),
          shadow: const Color(0xFF4A3720).withOpacity(0.14),
          popupBackground: const Color(0xFFFFFCF5),
        );
    }
  }
}

abstract final class ZhuoTheme {
  static ThemeData light() {
    const seed = Color(0xFF1D4ED8);
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF5F7FB),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.black.withOpacity(0.06)),
        ),
      ),
    );
  }

  static ThemeData dark() {
    const seed = Color(0xFF60A5FA);
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF101318),
      cardTheme: CardThemeData(
        elevation: 0,
        color: const Color(0xFF181C24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
      ),
    );
  }
}
