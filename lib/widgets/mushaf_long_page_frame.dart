import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Paints continuous vertical double-rule gold Mushaf margins along the left
/// and right edges of a long scrolling Mushaf page.
class MushafSideRails extends StatelessWidget {
  final Widget child;
  final Color color;

  const MushafSideRails({
    super.key,
    required this.child,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SideRailsPainter(color: color),
      child: child,
    );
  }
}

class _SideRailsPainter extends CustomPainter {
  final Color color;

  const _SideRailsPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 48 || size.height < 48) return;
    const outer = 8.0;
    const inner = 13.0;

    final outerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: 0.48);
    final innerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = color.withValues(alpha: 0.30);

    // Left & Right continuous vertical double-rules
    canvas.drawLine(Offset(outer, 0), Offset(outer, size.height), outerStroke);
    canvas.drawLine(Offset(inner, 0), Offset(inner, size.height), innerStroke);
    canvas.drawLine(
      Offset(size.width - outer, 0),
      Offset(size.width - outer, size.height),
      outerStroke,
    );
    canvas.drawLine(
      Offset(size.width - inner, 0),
      Offset(size.width - inner, size.height),
      innerStroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SideRailsPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Ornamental top or bottom horizontal cap with corner star medallions
/// matching the side rails of [MushafSideRails].
class MushafHorizontalCap extends StatelessWidget {
  final Color color;
  final bool isTop;

  const MushafHorizontalCap({
    super.key,
    required this.color,
    required this.isTop,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 22,
      width: double.infinity,
      child: CustomPaint(
        painter: _HorizontalCapPainter(color: color, isTop: isTop),
      ),
    );
  }
}

class _HorizontalCapPainter extends CustomPainter {
  final Color color;
  final bool isTop;

  const _HorizontalCapPainter({required this.color, required this.isTop});

  @override
  void paint(Canvas canvas, Size size) {
    const outer = 8.0;
    const inner = 13.0;
    final yOuter = isTop ? 8.0 : size.height - 8.0;
    final yInner = isTop ? 13.0 : size.height - 13.0;

    final outerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: 0.48);
    final innerStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = color.withValues(alpha: 0.30);

    canvas.drawLine(
      Offset(outer, yOuter),
      Offset(size.width - outer, yOuter),
      outerStroke,
    );
    canvas.drawLine(
      Offset(inner, yInner),
      Offset(size.width - inner, yInner),
      innerStroke,
    );

    final fill = Paint()..style = PaintingStyle.fill;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = color.withValues(alpha: 0.55);

    _drawStarMedallion(canvas, Offset(inner, yInner), 6.5, fill, line);
    _drawStarMedallion(
      canvas,
      Offset(size.width - inner, yInner),
      6.5,
      fill,
      line,
    );

    // Center diamond rosette
    final midY = (yOuter + yInner) / 2;
    fill.color = color.withValues(alpha: 0.40);
    final path = Path()
      ..moveTo(size.width / 2, midY - 3.0)
      ..lineTo(size.width / 2 + 3.0, midY)
      ..lineTo(size.width / 2, midY + 3.0)
      ..lineTo(size.width / 2 - 3.0, midY)
      ..close();
    canvas.drawPath(path, fill);
  }

  void _drawStarMedallion(
    Canvas canvas,
    Offset center,
    double radius,
    Paint fill,
    Paint stroke,
  ) {
    final path = Path();
    const points = 8;
    for (var i = 0; i < points * 2; i++) {
      final r = i.isEven ? radius : radius * 0.45;
      final angle = (i * math.pi / points) - math.pi / 2;
      final pt = Offset(
        center.dx + r * math.cos(angle),
        center.dy + r * math.sin(angle),
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();

    fill.color = color.withValues(alpha: 0.24);
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _HorizontalCapPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.isTop != isTop;
}
