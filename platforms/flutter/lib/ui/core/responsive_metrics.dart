import 'package:flutter/widgets.dart';

/// Constraint-driven layout metrics for the soft keyboard and host screens.
class KeyboardLayoutMetrics {
  const KeyboardLayoutMetrics({
    required this.isCompactWidth,
    required this.isLandscapeCompact,
    required this.isTabletWide,
    required this.candidateBarHeight,
    required this.preeditBarHeight,
    required this.keyHeight,
    required this.rowGap,
    required this.keyGap,
    required this.horizontalPadding,
    required this.maxContentWidth,
    required this.bottomSafePadding,
    required this.keyFontSize,
    required this.subLabelFontSize,
    required this.candidateColumns,
  });

  factory KeyboardLayoutMetrics.fromConstraints({
    required BoxConstraints constraints,
    required EdgeInsets safePadding,
    required double heightScale,
    required TextScaler textScaler,
  }) {
    final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 390.0;
    final height = constraints.maxHeight.isFinite
        ? constraints.maxHeight
        : 844.0;

    final isCompactWidth = width < 380.0;
    final isLandscapeCompact = height < 450.0;
    final isTabletWide = width >= 720.0;

    final scale = isLandscapeCompact ? 0.88 : heightScale.clamp(0.85, 1.25);
    final baseKeyHeight = isLandscapeCompact
        ? 34.0
        : (isTabletWide ? 52.0 : 45.0);
    final keyHeight = (baseKeyHeight * scale).clamp(32.0, 62.0);
    final rowGap = isLandscapeCompact ? 4.0 : (isTabletWide ? 8.0 : 6.0);
    final keyGap = isCompactWidth ? 3.5 : (isTabletWide ? 6.5 : 4.5);
    final horizontalPadding = isCompactWidth
        ? 3.0
        : (isTabletWide ? 16.0 : 5.0);
    final candidateBarHeight = isLandscapeCompact ? 38.0 : 44.0;
    final preeditBarHeight = isLandscapeCompact ? 20.0 : 24.0;
    final maxContentWidth = isTabletWide ? 680.0 : width;

    final effectiveTextScale = textScaler.scale(1.0).clamp(1.0, 1.25);
    final keyFontSize =
        (isLandscapeCompact ? 16.0 : 19.0) *
        (effectiveTextScale > 1.15 ? 0.96 : 1.0);
    final subLabelFontSize = isLandscapeCompact ? 9.0 : 10.0;
    final candidateColumns = width >= 600.0 ? 5 : (width >= 400.0 ? 4 : 3);

    return KeyboardLayoutMetrics(
      isCompactWidth: isCompactWidth,
      isLandscapeCompact: isLandscapeCompact,
      isTabletWide: isTabletWide,
      candidateBarHeight: candidateBarHeight,
      preeditBarHeight: preeditBarHeight,
      keyHeight: keyHeight,
      rowGap: rowGap,
      keyGap: keyGap,
      horizontalPadding: horizontalPadding,
      maxContentWidth: maxContentWidth,
      bottomSafePadding: safePadding.bottom,
      keyFontSize: keyFontSize,
      subLabelFontSize: subLabelFontSize,
      candidateColumns: candidateColumns,
    );
  }

  final bool isCompactWidth;
  final bool isLandscapeCompact;
  final bool isTabletWide;
  final double candidateBarHeight;
  final double preeditBarHeight;
  final double keyHeight;
  final double rowGap;
  final double keyGap;
  final double horizontalPadding;
  final double maxContentWidth;
  final double bottomSafePadding;
  final double keyFontSize;
  final double subLabelFontSize;
  final int candidateColumns;

  double get keyDeckHeight => (keyHeight * 4) + (rowGap * 3) + 12.0;
}
