import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// Semantic color tokens for the "Ink Indigo & Glacier Precision" design system.
@immutable
class ZhuoColors extends ThemeExtension<ZhuoColors> {
  const ZhuoColors({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceRecessed,
    required this.border,
    required this.borderStrong,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.brand,
    required this.brandSoft,
    required this.accent,
    required this.accentSoft,
    required this.success,
    required this.warning,
    required this.danger,
    required this.heroStart,
    required this.heroEnd,
    required this.shadow,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceRecessed;
  final Color border;
  final Color borderStrong;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkTertiary;
  final Color brand;
  final Color brandSoft;
  final Color accent;
  final Color accentSoft;
  final Color success;
  final Color warning;
  final Color danger;
  final Color heroStart;
  final Color heroEnd;
  final Color shadow;

  static final ZhuoColors light = ZhuoColors(
    canvas: const Color(0xFFF3F5F9),
    surface: const Color(0xFFFFFFFF),
    surfaceElevated: const Color(0xFFFFFFFF),
    surfaceRecessed: const Color(0xFFEBF0F6),
    border: const Color(0xFFE2E8F0),
    borderStrong: const Color(0xFFCBD5E1),
    inkPrimary: const Color(0xFF0F172A),
    inkSecondary: const Color(0xFF475569),
    inkTertiary: const Color(0xFF94A3B8),
    brand: const Color(0xFF1E40AF),
    brandSoft: const Color(0xFFEFF6FF),
    accent: const Color(0xFF0284C7),
    accentSoft: const Color(0xFFE0F2FE),
    success: const Color(0xFF059669),
    warning: const Color(0xFFD97706),
    danger: const Color(0xFFDC2626),
    heroStart: const Color(0xFF0F172E),
    heroEnd: const Color(0xFF1E3A8A),
    shadow: const Color(0xFF0F172A).withOpacity(0.05),
  );

  static final ZhuoColors dark = ZhuoColors(
    canvas: const Color(0xFF0B0F19),
    surface: const Color(0xFF131A29),
    surfaceElevated: const Color(0xFF182235),
    surfaceRecessed: const Color(0xFF1D273B),
    border: Colors.white.withOpacity(0.08),
    borderStrong: Colors.white.withOpacity(0.15),
    inkPrimary: const Color(0xFFF8FAFC),
    inkSecondary: const Color(0xFF94A3B8),
    inkTertiary: const Color(0xFF64748B),
    brand: const Color(0xFF60A5FA),
    brandSoft: const Color(0xFF172554),
    accent: const Color(0xFF38BDF8),
    accentSoft: const Color(0xFF0C2D48),
    success: const Color(0xFF34D399),
    warning: const Color(0xFFFBBF24),
    danger: const Color(0xFFFB7185),
    heroStart: const Color(0xFF111C38),
    heroEnd: const Color(0xFF1D3368),
    shadow: Colors.black.withOpacity(0.32),
  );

  @override
  ZhuoColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceRecessed,
    Color? border,
    Color? borderStrong,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? brand,
    Color? brandSoft,
    Color? accent,
    Color? accentSoft,
    Color? success,
    Color? warning,
    Color? danger,
    Color? heroStart,
    Color? heroEnd,
    Color? shadow,
  }) {
    return ZhuoColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceRecessed: surfaceRecessed ?? this.surfaceRecessed,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkTertiary: inkTertiary ?? this.inkTertiary,
      brand: brand ?? this.brand,
      brandSoft: brandSoft ?? this.brandSoft,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      heroStart: heroStart ?? this.heroStart,
      heroEnd: heroEnd ?? this.heroEnd,
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  ZhuoColors lerp(ThemeExtension<ZhuoColors>? other, double t) {
    if (other is! ZhuoColors) return this;
    return ZhuoColors(
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceElevated:
          Color.lerp(surfaceElevated, other.surfaceElevated, t) ??
          surfaceElevated,
      surfaceRecessed:
          Color.lerp(surfaceRecessed, other.surfaceRecessed, t) ??
          surfaceRecessed,
      border: Color.lerp(border, other.border, t) ?? border,
      borderStrong:
          Color.lerp(borderStrong, other.borderStrong, t) ?? borderStrong,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t) ?? inkPrimary,
      inkSecondary:
          Color.lerp(inkSecondary, other.inkSecondary, t) ?? inkSecondary,
      inkTertiary: Color.lerp(inkTertiary, other.inkTertiary, t) ?? inkTertiary,
      brand: Color.lerp(brand, other.brand, t) ?? brand,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t) ?? brandSoft,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      success: Color.lerp(success, other.success, t) ?? success,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      heroStart: Color.lerp(heroStart, other.heroStart, t) ?? heroStart,
      heroEnd: Color.lerp(heroEnd, other.heroEnd, t) ?? heroEnd,
      shadow: Color.lerp(shadow, other.shadow, t) ?? shadow,
    );
  }
}

/// Convenient access to [ZhuoColors] from any [BuildContext].
extension ZhuoColorsBuildContext on BuildContext {
  ZhuoColors get zhuo {
    final ext = Theme.of(this).extension<ZhuoColors>();
    if (ext != null) return ext;
    return Theme.of(this).brightness == Brightness.dark
        ? ZhuoColors.dark
        : ZhuoColors.light;
  }
}

abstract final class ZhuoTheme {
  /// Tabular numeric font feature list for aligned counters, stats, and slider readouts.
  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  /// Returns a copy of [style] with tabular figures enabled.
  static TextStyle tabular(TextStyle style) =>
      style.copyWith(fontFeatures: tabularFigures);

  static ThemeData light() =>
      _build(brightness: Brightness.light, colors: ZhuoColors.light);

  static ThemeData dark() =>
      _build(brightness: Brightness.dark, colors: ZhuoColors.dark);

  static ThemeData _build({
    required Brightness brightness,
    required ZhuoColors colors,
  }) {
    final isDark = brightness == Brightness.dark;
    final onBrand = isDark ? const Color(0xFF06131E) : Colors.white;

    final baseScheme = ColorScheme.fromSeed(
      seedColor: colors.brand,
      brightness: brightness,
    );
    final colorScheme = baseScheme.copyWith(
      primary: colors.brand,
      onPrimary: onBrand,
      primaryContainer: colors.brandSoft,
      onPrimaryContainer: isDark ? colors.brand : colors.heroEnd,
      secondary: colors.accent,
      onSecondary: onBrand,
      secondaryContainer: colors.accentSoft,
      onSecondaryContainer: isDark ? colors.accent : const Color(0xFF075985),
      surface: colors.surface,
      onSurface: colors.inkPrimary,
      onSurfaceVariant: colors.inkSecondary,
      outline: colors.borderStrong,
      outlineVariant: colors.border,
      error: colors.danger,
      surfaceContainerLowest: colors.canvas,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.surfaceElevated,
      surfaceContainerHigh: colors.surfaceRecessed,
      surfaceContainerHighest: colors.surfaceRecessed,
    );

    final textTheme = _buildTextTheme(colors);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.canvas,
      canvasColor: colors.surface,
      textTheme: textTheme,
      splashColor: colors.brand.withOpacity(0.08),
      highlightColor: colors.brand.withOpacity(0.04),
      extensions: <ThemeExtension<dynamic>>[colors],
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: colors.inkPrimary,
        titleTextStyle: textTheme.titleLarge,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colors.border),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.border,
        thickness: 0.5,
        space: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: colors.brandSoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? colors.brand : colors.inkTertiary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            height: 1.15,
            letterSpacing: -0.1,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.brand : colors.inkSecondary,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colors.surface,
        elevation: 0,
        minWidth: 78,
        indicatorColor: colors.brandSoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        selectedIconTheme: IconThemeData(size: 22, color: colors.brand),
        unselectedIconTheme: IconThemeData(size: 22, color: colors.inkTertiary),
        selectedLabelTextStyle: TextStyle(
          fontSize: 11.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: colors.brand,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 11.5,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: colors.inkSecondary,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colors.inkTertiary.withOpacity(0.5);
          }
          if (states.contains(WidgetState.selected)) {
            return isDark ? const Color(0xFF06131E) : Colors.white;
          }
          return isDark ? colors.inkSecondary : Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colors.surfaceRecessed.withOpacity(0.6);
          }
          if (states.contains(WidgetState.selected)) {
            return colors.brand;
          }
          return isDark ? colors.surfaceRecessed : const Color(0xFFCBD5E1);
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return colors.borderStrong.withOpacity(isDark ? 0.9 : 0.45);
        }),
        trackOutlineWidth: WidgetStateProperty.all(1),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: colors.brand,
        inactiveTrackColor: colors.surfaceRecessed,
        thumbColor: isDark ? colors.accent : colors.brand,
        overlayColor: colors.brand.withOpacity(0.14),
        activeTickMarkColor: onBrand.withOpacity(0.55),
        inactiveTickMarkColor: colors.borderStrong,
        valueIndicatorColor: colors.heroStart,
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFeatures: tabularFigures,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceRecessed.withOpacity(isDark ? 0.72 : 0.62),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        hintStyle: TextStyle(
          color: colors.inkTertiary,
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
        labelStyle: TextStyle(
          color: colors.inkSecondary,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        floatingLabelStyle: TextStyle(
          color: colors.brand,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.brand, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.danger, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: colors.borderStrong),
        ),
        titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: 18),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colors.inkSecondary,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          backgroundColor: colors.brand,
          foregroundColor: onBrand,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          minimumSize: const Size(0, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.inkPrimary,
          side: BorderSide(color: colors.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          minimumSize: const Size(0, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.brand,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.surfaceRecessed.withOpacity(
          isDark ? 0.85 : 0.72,
        ),
        selectedColor: colors.brandSoft,
        disabledColor: colors.surfaceRecessed.withOpacity(0.4),
        checkmarkColor: colors.brand,
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: colors.inkPrimary,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: colors.brand,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.brandSoft;
            }
            return colors.surface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.brand;
            }
            return colors.inkSecondary;
          }),
          side: WidgetStateProperty.all(BorderSide(color: colors.borderStrong)),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  static TextTheme _buildTextTheme(ZhuoColors colors) {
    return TextTheme(
      headlineSmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.45,
        height: 1.25,
        color: colors.inkPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
        height: 1.25,
        color: colors.inkPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        height: 1.3,
        color: colors.inkPrimary,
      ),
      titleSmall: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        height: 1.3,
        color: colors.inkPrimary,
      ),
      bodyLarge: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: colors.inkPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: colors.inkPrimary,
      ),
      bodySmall: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: colors.inkSecondary,
      ),
      labelLarge: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: colors.inkPrimary,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.05,
        color: colors.inkSecondary,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.15,
        color: colors.inkTertiary,
      ),
    );
  }
}
