import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Vector ornamental Islamic frame painted *behind* mushaf page content.
///
/// Drawn with a canvas (not a bitmap asset) so it stays crisp at any DPI and
/// page size, and adapts to the active reading theme through [color]
/// (usually the theme's `secondaryColor` gold). The composition follows the
/// classic printed-mushaf margin: a fine outer rule, a hairline inner rule,
/// eight-pointed star medallions on the four corners and small diamond
/// rosettes at the middle of every edge.
class MushafOrnamentalFrame extends StatelessWidget {
  final Widget child;
  final Color color;

  /// Padding added inside the frame so content never collides with the
  /// rules or medallions.
  final EdgeInsetsGeometry padding;

  /// Set false for a minimal two-rule frame without medallions.
  final bool showOrnaments;

  const MushafOrnamentalFrame({
    super.key,
    required this.child,
    required this.color,
    this.padding = const EdgeInsets.all(18),
    this.showOrnaments = true,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _OrnamentalFramePainter(color: color, showOrnaments: showOrnaments),
      isComplex: true,
      willChange: false,
      child: Padding(padding: padding, child: child),
    );
  }
}

class _OrnamentalFramePainter extends CustomPainter {
  final Color color;
  final bool showOrnaments;

  const _OrnamentalFramePainter({required this.color, required this.showOrnaments});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || size.width < 48 || size.height < 48) return;

    final w = size.width;
    final h = size.height;
    final minSide = math.min(w, h);

    // Adaptive insets keep the ornament proportional on any page size.
    final outer = _clamp(minSide * 0.020, 6.0, 11.0);
    final gap = _clamp(minSide * 0.009, 3.5, 6.0);
    final inner = outer + gap;

    final outerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: 0.48);
    final innerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = color.withValues(alpha: 0.30);

    final outerRect = Rect.fromLTRB(outer, outer, w - outer, h - outer);
    final innerRect = Rect.fromLTRB(inner, inner, w - inner, h - inner);

    canvas.drawRRect(
      RRect.fromRectAndRadius(outerRect, const Radius.circular(4)),
      outerStroke,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, const Radius.circular(2.5)),
      innerStroke,
    );

    if (!showOrnaments) return;

    final fill = Paint()..style = PaintingStyle.fill;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = color.withValues(alpha: 0.55);

    // Eight-pointed star medallions sitting on the four inner corners.
    final medallionRadius = _clamp(minSide * 0.016, 5.0, 8.5);
    for (final corner in [
      Offset(inner, inner),
      Offset(w - inner, inner),
      Offset(inner, h - inner),
      Offset(w - inner, h - inner),
    ]) {
      _drawStarMedallion(canvas, corner, medallionRadius, fill, line, color);
    }

    // Small diamond rosettes at the middle of each edge, in the gap between
    // the two rules — echoes the printed rub'-el-hizb glyphs.
    final midGapTop = (outer + inner) / 2;
    final diamond = _clamp(minSide * 0.008, 2.4, 3.6);
    fill.color = color.withValues(alpha: 0.34);
    _drawDiamond(canvas, Offset(w / 2, midGapTop), diamond, fill);
    _drawDiamond(canvas, Offset(w / 2, h - midGapTop), diamond, fill);
    _drawDiamond(canvas, Offset(midGapTop, h / 2), diamond, fill);
    _drawDiamond(canvas, Offset(w - midGapTop, h / 2), diamond, fill);
  }

  void _drawStarMedallion(
    Canvas canvas,
    Offset center,
    double radius,
    Paint fill,
    Paint stroke,
    Color color,
  ) {
    final path = Path();
    const points = 8;
    for (var i = 0; i < points * 2; i++) {
      final angle = (i * math.pi) / points - math.pi / 2;
      final r = i.isEven ? radius : radius * 0.42;
      final vertex = Offset(
        center.dx + r * math.cos(angle),
        center.dy + r * math.sin(angle),
      );
      if (i == 0) {
        path.moveTo(vertex.dx, vertex.dy);
      } else {
        path.lineTo(vertex.dx, vertex.dy);
      }
    }
    path.close();

    fill.color = color.withValues(alpha: 0.12);
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);

    // Center dot of the rosette.
    fill.color = color.withValues(alpha: 0.7);
    canvas.drawCircle(center, math.max(1.0, radius * 0.16), fill);
  }

  void _drawDiamond(Canvas canvas, Offset center, double size, Paint fill) {
    final path = Path()
      ..moveTo(center.dx, center.dy - size)
      ..lineTo(center.dx + size, center.dy)
      ..lineTo(center.dx, center.dy + size)
      ..lineTo(center.dx - size, center.dy)
      ..close();
    canvas.drawPath(path, fill);
  }

  double _clamp(double value, double min, double max) =>
      value.isNaN ? min : value.clamp(min, max);

  @override
  bool shouldRepaint(_OrnamentalFramePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.showOrnaments != showOrnaments;
}
