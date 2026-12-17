import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'zhuo_theme.dart';

/// Standard spacing scale for the ZhuoInput mobile UI.
abstract final class ZhuoSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
}

/// Vertical rhythm spacer between top-level section blocks.
class ZhuoSectionGap extends StatelessWidget {
  const ZhuoSectionGap({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return SizedBox(height: compact ? 10 : 14);
  }
}

/// Vector brand emblem matching the ZhuoInput app icon:
/// midnight-indigo squircle, crisp white geometric "Z", and glacier-cyan lightning bolt.
class ZhuoBrandMark extends StatelessWidget {
  const ZhuoBrandMark({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: const _ZhuoBrandMarkPainter(),
        isComplex: true,
        willChange: false,
      ),
    );
  }
}

class _ZhuoBrandMarkPainter extends CustomPainter {
  const _ZhuoBrandMarkPainter();

  static const double _designInset = 100.0;
  static const double _designSize = 824.0;
  static const double _designRadius = 185.0;

  static const List<(double, double)> _boltSilhouette = <(double, double)>[
    (0.60, 0.06),
    (0.25, 0.555),
    (0.455, 0.555),
    (0.30, 0.94),
    (0.765, 0.40),
    (0.55, 0.40),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    if (s <= 0) return;

    double map(double v) => (v - _designInset) / _designSize * s;
    double scale(double v) => v / _designSize * s;
    Offset pt(double x, double y) => Offset(map(x), map(y));

    final squircle = _squirclePath(s, scale(_designRadius));

    canvas.save();
    canvas.clipPath(squircle);

    // Deep midnight-indigo field.
    final bgRect = Rect.fromLTWH(0, 0, s, s);
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment(-0.88, -0.98),
        end: Alignment(0.92, 1.01),
        colors: <Color>[
          Color(0xFF1D327A),
          Color(0xFF122152),
          Color(0xFF0A1434),
          Color(0xFF050A1A),
        ],
        stops: <double>[0.0, 0.42, 0.76, 1.0],
      ).createShader(bgRect);
    canvas.drawRect(bgRect, bgPaint);

    // Glacier storm glow behind the lightning bolt.
    final glowCenter = pt(730, 530);
    final glowRadius = scale(440);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          const Color(0xFF4FC8FF).withOpacity(0.32),
          const Color(0xFF2E7BFF).withOpacity(0.10),
          const Color(0xFF2E7BFF).withOpacity(0.0),
        ],
        stops: const <double>[0.0, 0.6, 1.0],
      ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius));
    canvas.drawCircle(glowCenter, glowRadius, glowPaint);

    // Electric glacier-cyan lightning bolt.
    final boltPath = _lightningBoltPath(
      center: pt(750, 515),
      width: scale(330),
      height: scale(840),
      rotationDegrees: 5,
    );

    if (s >= 20) {
      final boltGlowPaint = Paint()
        ..color = const Color(0xFF38BDF8).withOpacity(0.50)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          math.max(1.2, scale(28)),
        );
      canvas.drawPath(boltPath, boltGlowPaint);
    }

    final boltGradientRect = Rect.fromPoints(pt(640, 110), pt(880, 920));
    final boltFillPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFFE4FDFF),
          Color(0xFF7FE6FF),
          Color(0xFF38BDF8),
          Color(0xFF2F6BFF),
        ],
        stops: <double>[0.0, 0.38, 0.72, 1.0],
      ).createShader(boltGradientRect);
    canvas.drawPath(boltPath, boltFillPaint);

    final boltRimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.4, scale(4))
      ..color = const Color(0xFFE8FEFF).withOpacity(0.45);
    canvas.drawPath(boltPath, boltRimPaint);

    // Crisp white geometric "Z" monogram.
    final zPath = _roundedPolygonPath(
      _zMonogramPoints(
        x0: map(230),
        x1: map(670),
        y0: map(322),
        y1: map(712),
        bar: scale(106),
      ),
      radius: scale(10),
    );
    final zRect = Rect.fromLTRB(map(230), map(322), map(670), map(712));
    final zPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Color(0xFFFFFFFF),
          Color(0xFFFCFEFF),
          Color(0xFFD9EAFF),
        ],
        stops: <double>[0.0, 0.55, 1.0],
      ).createShader(zRect);
    canvas.drawPath(zPath, zPaint);

    // Top glass sheen.
    final sheenRect = Rect.fromLTWH(0, 0, s, s * 0.44);
    final sheenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          Colors.white.withOpacity(0.16),
          Colors.white.withOpacity(0.0),
        ],
      ).createShader(sheenRect);
    canvas.drawRect(sheenRect, sheenPaint);

    canvas.restore();

    // Subtle crisp border rim so the emblem separates cleanly on dark & light bars.
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = Colors.white.withOpacity(0.20);
    canvas.drawPath(squircle, rimPaint);
  }

  Path _squirclePath(double s, double r) {
    final c = 0.55 * r;
    return Path()
      ..moveTo(r, 0)
      ..lineTo(s - r, 0)
      ..cubicTo(s - r + c, 0, s, r - c, s, r)
      ..lineTo(s, s - r)
      ..cubicTo(s, s - r + c, s - r + c, s, s - r, s)
      ..lineTo(r, s)
      ..cubicTo(r - c, s, 0, s - r + c, 0, s - r)
      ..lineTo(0, r)
      ..cubicTo(0, r - c, r - c, 0, r, 0)
      ..close();
  }

  Path _lightningBoltPath({
    required Offset center,
    required double width,
    required double height,
    required double rotationDegrees,
  }) {
    final radians = rotationDegrees * math.pi / 180.0;
    final cosA = math.cos(radians);
    final sinA = math.sin(radians);
    final path = Path();
    for (int i = 0; i < _boltSilhouette.length; i++) {
      final (nx, ny) = _boltSilhouette[i];
      final x = (nx - 0.5) * width;
      final y = (ny - 0.5) * height;
      final rx = center.dx + x * cosA - y * sinA;
      final ry = center.dy + x * sinA + y * cosA;
      if (i == 0) {
        path.moveTo(rx, ry);
      } else {
        path.lineTo(rx, ry);
      }
    }
    path.close();
    return path;
  }

  List<Offset> _zMonogramPoints({
    required double x0,
    required double x1,
    required double y0,
    required double y1,
    required double bar,
  }) {
    final halfDiagonal = (x1 - x0) / 2.0;
    final middleTop = y0 + bar;
    final middleBottom = y1 - bar;
    return <Offset>[
      Offset(x0, y0),
      Offset(x1, y0),
      Offset(x1, middleTop),
      Offset(x1 - halfDiagonal, middleBottom),
      Offset(x1, middleBottom),
      Offset(x1, y1),
      Offset(x0, y1),
      Offset(x0, middleBottom),
      Offset(x1 - halfDiagonal, middleTop),
      Offset(x0, middleTop),
    ];
  }

  Path _roundedPolygonPath(List<Offset> points, {required double radius}) {
    final count = points.length;
    final path = Path();
    for (int i = 0; i < count; i++) {
      final curr = points[i];
      final prev = points[(i + count - 1) % count];
      final next = points[(i + 1) % count];
      final incoming = _unit(prev - curr);
      final outgoing = _unit(next - curr);
      final start = curr + incoming * radius;
      final end = curr + outgoing * radius;
      if (i == 0) {
        path.moveTo(start.dx, start.dy);
      } else {
        path.lineTo(start.dx, start.dy);
      }
      path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }
    path.close();
    return path;
  }

  Offset _unit(Offset v) {
    final len = v.distance;
    if (len <= 0) return Offset.zero;
    return Offset(v.dx / len, v.dy / len);
  }

  @override
  bool shouldRepaint(covariant _ZhuoBrandMarkPainter oldDelegate) => false;
}

/// Centers page content on tablets/wide screens with responsive horizontal padding.
class ZhuoPageContainer extends StatelessWidget {
  const ZhuoPageContainer({
    super.key,
    required this.child,
    this.padding,
    this.maxWidth = 760,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isCompactHeight = size.height < 520;
    final horizontal = size.width >= 720
        ? 24.0
        : (size.width < 390 ? 12.0 : 16.0);
    final vertical = isCompactHeight ? 8.0 : (size.width >= 720 ? 18.0 : 14.0);
    final resolvedPadding =
        padding ??
        EdgeInsets.symmetric(horizontal: horizontal, vertical: vertical);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(
          width: double.infinity,
          child: Padding(padding: resolvedPadding, child: child),
        ),
      ),
    );
  }
}

/// Refined elevated surface card with hairline border and subtle ambient light-mode shadow.
class ZhuoSurfaceCard extends StatelessWidget {
  const ZhuoSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.backgroundColor,
    this.border,
    this.gradient,
    this.radius = 18,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;
  final Border? border;
  final Gradient? gradient;
  final double radius;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(radius);

    final shadows = gradient != null
        ? <BoxShadow>[
            BoxShadow(
              color: zhuo.heroStart.withOpacity(isDark ? 0.42 : 0.18),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ]
        : isDark
        ? const <BoxShadow>[]
        : <BoxShadow>[
            BoxShadow(
              color: zhuo.shadow,
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
            BoxShadow(
              color: const Color(0xFF0F172A).withOpacity(0.03),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null ? (backgroundColor ?? zhuo.surface) : null,
        gradient: gradient,
        borderRadius: borderRadius,
        border: border ?? Border.all(color: zhuo.border, width: 1),
        boxShadow: shadows,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        clipBehavior: clipBehavior,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Rounded squircle icon badge tinted with the accent or semantic color.
class ZhuoIconBadge extends StatelessWidget {
  const ZhuoIconBadge({
    super.key,
    required this.icon,
    this.color,
    this.size = 34,
    this.iconSize,
  });

  final IconData icon;
  final Color? color;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tint = color ?? zhuo.brand;

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withOpacity(isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(size * 0.30),
        border: Border.all(
          color: tint.withOpacity(isDark ? 0.28 : 0.16),
          width: 0.75,
        ),
      ),
      child: Icon(icon, size: iconSize ?? (size * 0.54), color: tint),
    );
  }
}

/// Tactile section header with optional squircle icon badge, subtitle, and trailing widget.
class ZhuoSectionHeader extends StatelessWidget {
  const ZhuoSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (icon != null) ...[
          ZhuoIconBadge(icon: icon!, color: iconColor ?? zhuo.brand, size: 34),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: textTheme.bodySmall?.copyWith(
                    color: zhuo.inkSecondary,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Flexible(flex: 0, child: trailing!),
        ],
      ],
    );
  }
}

/// Compact semantic status pill with optional glowing indicator dot or icon.
class ZhuoStatusPill extends StatelessWidget {
  const ZhuoStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.showDot = true,
    this.icon,
  });

  final String label;
  final Color color;
  final bool showDot;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withOpacity(isDark ? 0.36 : 0.22),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
          ] else if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: color.withOpacity(isDark ? 0.55 : 0.35),
                    blurRadius: 5,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.15,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.05,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// iOS-style grouped container card separating rows with crisp inset 0.5px hairlines.
class ZhuoGroupedList extends StatelessWidget {
  const ZhuoGroupedList({
    super.key,
    required this.children,
    this.dividerIndent = 16,
    this.radius = 18,
    this.backgroundColor,
  });

  final List<Widget> children;
  final double dividerIndent;
  final double radius;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final items = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i < children.length - 1) {
        items.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: dividerIndent,
            endIndent: 16,
            color: zhuo.border,
          ),
        );
      }
    }

    return ZhuoSurfaceCard(
      padding: EdgeInsets.zero,
      radius: radius,
      backgroundColor: backgroundColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
  }
}

/// Overflow-safe settings toggle row with optional squircle icon badge and subtitle.
class ZhuoSwitchRow extends StatelessWidget {
  const ZhuoSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    required this.value,
    required this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
    this.semanticsIdentifier,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final bool value;
  final ValueChanged<bool> onChanged;
  final EdgeInsetsGeometry padding;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    final row = InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...[
              ZhuoIconBadge(
                icon: icon!,
                color: iconColor ?? zhuo.brand,
                size: 32,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: zhuo.inkPrimary,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: textTheme.bodySmall?.copyWith(
                        color: zhuo.inkSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );

    if (semanticsIdentifier == null) return row;
    return Semantics(
      identifier: semanticsIdentifier,
      toggled: value,
      child: row,
    );
  }
}

/// Segment descriptor for [ZhuoSegmentedControl].
class ZhuoSegmentItem<T> {
  const ZhuoSegmentItem({
    required this.value,
    required this.label,
    this.icon,
    this.semanticsIdentifier,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? semanticsIdentifier;
}

/// Recessed-track pill segmented control with an animated sliding elevated thumb.
class ZhuoSegmentedControl<T> extends StatelessWidget {
  const ZhuoSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.semanticsIdentifier,
  });

  final List<ZhuoSegmentItem<T>> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedIndex = items.indexWhere((e) => e.value == selected);
    final activeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final count = items.length;
    final alignmentX = count <= 1
        ? 0.0
        : -1.0 + (2.0 * activeIndex / (count - 1));

    final control = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: zhuo.surfaceRecessed,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: zhuo.border, width: 0.75),
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment(alignmentX, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / count,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: zhuo.surfaceElevated,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: isDark
                          ? zhuo.borderStrong
                          : zhuo.border.withOpacity(0.85),
                      width: 0.75,
                    ),
                    boxShadow: isDark
                        ? const <BoxShadow>[]
                        : <BoxShadow>[
                            BoxShadow(
                              color: const Color(0xFF0F172A).withOpacity(0.08),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: <Widget>[
              for (final item in items)
                Expanded(
                  child: _SegmentButton<T>(
                    item: item,
                    selected: item.value == selected,
                    onTap: () {
                      if (item.value != selected) {
                        onChanged(item.value);
                      }
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    if (semanticsIdentifier == null) return control;
    return Semantics(identifier: semanticsIdentifier, child: control);
  }
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final ZhuoSegmentItem<T> item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final foreground = selected ? zhuo.brand : zhuo.inkSecondary;

    final content = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (item.icon != null) ...[
              Icon(item.icon, size: 15, color: foreground),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Semantics(
      button: true,
      selected: selected,
      identifier: item.semanticsIdentifier,
      child: Material(type: MaterialType.transparency, child: content),
    );
  }
}
