import 'package:material_ui/material_ui.dart';

import '../../models/stroke.dart';
import '../theme/board_theme.dart';

/// Clean custom vector nib icons matching Freeform/PencilKit silhouettes.
class ToolIcon extends StatelessWidget {
  const ToolIcon({
    super.key,
    required this.tool,
    required this.inkColor,
    required this.dark,
    required this.selected,
    this.size = 26,
  });

  final CanvasTool tool;
  final Color inkColor;
  final bool dark;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      offset: Offset(0, selected ? -0.14 : 0),
      child: SizedBox(
        width: size,
        height: size * 1.15,
        child: CustomPaint(
          painter: _ToolGlyphPainter(
            tool: tool,
            inkColor: inkColor,
            bodyColor: dark ? const Color(0xFF3A3D45) : const Color(0xFFE7E9EE),
            outlineColor: BoardTheme.chromeInk(dark).withValues(
              alpha: selected ? 0.85 : 0.45,
            ),
            accentColor: BoardTheme.accent(dark),
            selected: selected,
          ),
        ),
      ),
    );
  }
}

class _ToolGlyphPainter extends CustomPainter {
  _ToolGlyphPainter({
    required this.tool,
    required this.inkColor,
    required this.bodyColor,
    required this.outlineColor,
    required this.accentColor,
    required this.selected,
  });

  final CanvasTool tool;
  final Color inkColor;
  final Color bodyColor;
  final Color outlineColor;
  final Color accentColor;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final outline = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeJoin = StrokeJoin.round;

    switch (tool) {
      case CanvasTool.pen:
        // Fountain/fine pen tip silhouette.
        final barrel = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - w * 0.24, h * 0.42, cx + w * 0.24, h * 0.96),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        );
        canvas.drawRRect(barrel, Paint()..color = bodyColor);
        canvas.drawRRect(barrel, outline);
        final collar = Rect.fromLTRB(cx - w * 0.26, h * 0.44, cx + w * 0.26, h * 0.54);
        canvas.drawRect(collar, Paint()..color = inkColor);
        final nib = Path()
          ..moveTo(cx, h * 0.08)
          ..lineTo(cx + w * 0.22, h * 0.42)
          ..lineTo(cx - w * 0.22, h * 0.42)
          ..close();
        canvas.drawPath(nib, Paint()..color = inkColor);
        canvas.drawPath(nib, outline);

      case CanvasTool.marker:
        // Bold rounded marker barrel.
        final barrel = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - w * 0.30, h * 0.34, cx + w * 0.30, h * 0.96),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        );
        canvas.drawRRect(barrel, Paint()..color = bodyColor);
        canvas.drawRRect(barrel, outline);
        final band = Rect.fromLTRB(cx - w * 0.30, h * 0.46, cx + w * 0.30, h * 0.60);
        canvas.drawRect(band, Paint()..color = inkColor);
        final tip = Path()
          ..moveTo(cx - w * 0.14, h * 0.34)
          ..lineTo(cx - w * 0.10, h * 0.14)
          ..quadraticBezierTo(cx, h * 0.06, cx + w * 0.10, h * 0.14)
          ..lineTo(cx + w * 0.14, h * 0.34)
          ..close();
        canvas.drawPath(tip, Paint()..color = inkColor);
        canvas.drawPath(tip, outline);

      case CanvasTool.highlighter:
        // Chisel-tip highlighter.
        final barrel = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - w * 0.32, h * 0.36, cx + w * 0.32, h * 0.96),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        canvas.drawRRect(barrel, Paint()..color = bodyColor);
        canvas.drawRRect(barrel, outline);
        final band = Rect.fromLTRB(
          cx - w * 0.32,
          h * 0.44,
          cx + w * 0.32,
          h * 0.64,
        );
        canvas.drawRect(band, Paint()..color = inkColor.withValues(alpha: 0.55));
        final tip = Path()
          ..moveTo(cx - w * 0.20, h * 0.36)
          ..lineTo(cx - w * 0.18, h * 0.16)
          ..lineTo(cx + w * 0.18, h * 0.08)
          ..lineTo(cx + w * 0.20, h * 0.36)
          ..close();
        canvas.drawPath(tip, Paint()..color = inkColor.withValues(alpha: 0.65));
        canvas.drawPath(tip, outline);

      case CanvasTool.pencil:
        // Graphite wood pencil silhouette.
        final body = Rect.fromLTRB(cx - w * 0.24, h * 0.38, cx + w * 0.24, h * 0.96);
        canvas.drawRect(body, Paint()..color = bodyColor);
        canvas.drawRect(body, outline);
        final stripe = Rect.fromLTRB(cx - w * 0.08, h * 0.38, cx + w * 0.08, h * 0.96);
        canvas.drawRect(stripe, Paint()..color = inkColor.withValues(alpha: 0.25));
        final cone = Path()
          ..moveTo(cx, h * 0.08)
          ..lineTo(cx + w * 0.24, h * 0.38)
          ..lineTo(cx - w * 0.24, h * 0.38)
          ..close();
        canvas.drawPath(cone, Paint()..color = const Color(0xFFE6C8A0));
        canvas.drawPath(cone, outline);
        final lead = Path()
          ..moveTo(cx, h * 0.08)
          ..lineTo(cx + w * 0.09, h * 0.20)
          ..lineTo(cx - w * 0.09, h * 0.20)
          ..close();
        canvas.drawPath(lead, Paint()..color = inkColor.withValues(alpha: 0.85));

      case CanvasTool.eraser:
        // Soft coral/white beveled eraser.
        final bottom = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - w * 0.28, h * 0.36, cx + w * 0.28, h * 0.96),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        canvas.drawRRect(bottom, Paint()..color = bodyColor);
        canvas.drawRRect(bottom, outline);
        final tip = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - w * 0.28, h * 0.14, cx + w * 0.28, h * 0.48),
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
        );
        canvas.drawRRect(
          tip,
          Paint()..color = selected ? const Color(0xFFFF8F8A) : const Color(0xFFF1B3B0),
        );
        canvas.drawRRect(tip, outline);

      case CanvasTool.lasso:
        // Dashed selection loop.
        final loop = Rect.fromCenter(
          center: Offset(cx, h * 0.50),
          width: w * 0.68,
          height: h * 0.52,
        );
        final dashColor = selected ? accentColor : outlineColor;
        final dashPaint = Paint()
          ..color = dashColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7;
        final path = Path()..addOval(loop);
        for (final metric in path.computeMetrics()) {
          var d = 0.0;
          while (d < metric.length) {
            final next = (d + 4.2).clamp(0.0, metric.length);
            canvas.drawPath(metric.extractPath(d, next), dashPaint);
            d = next + 3.2;
          }
        }

      case CanvasTool.select:
        final arrow = Path()
          ..moveTo(w * 0.28, h * 0.14)
          ..lineTo(w * 0.28, h * 0.80)
          ..lineTo(w * 0.45, h * 0.63)
          ..lineTo(w * 0.60, h * 0.88)
          ..lineTo(w * 0.70, h * 0.82)
          ..lineTo(w * 0.56, h * 0.58)
          ..lineTo(w * 0.78, h * 0.58)
          ..close();
        canvas.drawPath(arrow, Paint()..color = selected ? accentColor : bodyColor);
        canvas.drawPath(arrow, outline);

      case CanvasTool.hand:
        final palm = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, h * 0.60), width: w * 0.48, height: h * 0.36),
          const Radius.circular(6),
        );
        canvas.drawRRect(palm, Paint()..color = selected ? accentColor.withValues(alpha: 0.25) : bodyColor);
        canvas.drawRRect(palm, outline);
        for (final fx in [0.34, 0.45, 0.56, 0.66]) {
          final finger = RRect.fromRectAndRadius(
            Rect.fromLTRB(w * fx - 2.2, h * 0.20, w * fx + 2.2, h * 0.52),
            const Radius.circular(2.2),
          );
          canvas.drawRRect(finger, Paint()..color = selected ? accentColor : outlineColor);
        }

      case CanvasTool.stickyNote:
        final note = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, h * 0.50), width: w * 0.68, height: h * 0.62),
          const Radius.circular(4),
        );
        canvas.drawRRect(note, Paint()..color = const Color(0xFFFFF3A3));
        canvas.drawRRect(note, outline);

      case CanvasTool.text:
        final tp = TextPainter(
          text: TextSpan(
            text: 'T',
            style: TextStyle(
              fontSize: h * 0.56,
              fontWeight: FontWeight.w700,
              color: selected ? accentColor : outlineColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(cx - tp.width * 0.5, h * 0.5 - tp.height * 0.5));
        tp.dispose();

      case CanvasTool.shape:
        final rect = Rect.fromCenter(center: Offset(cx, h * 0.50), width: w * 0.64, height: h * 0.50);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)),
          Paint()..color = (selected ? accentColor : outlineColor).withValues(alpha: 0.22),
        );
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(4)), outline);

      case CanvasTool.connector:
        final linePaint = Paint()
          ..color = selected ? accentColor : outlineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(w * 0.20, h * 0.72), Offset(w * 0.78, h * 0.28), linePaint);
        canvas.drawCircle(Offset(w * 0.20, h * 0.72), 2.5, Paint()..color = linePaint.color);
        canvas.drawCircle(Offset(w * 0.78, h * 0.28), 2.5, Paint()..color = linePaint.color);
    }
  }

  @override
  bool shouldRepaint(covariant _ToolGlyphPainter oldDelegate) =>
      oldDelegate.tool != tool ||
      oldDelegate.inkColor != inkColor ||
      oldDelegate.bodyColor != bodyColor ||
      oldDelegate.outlineColor != outlineColor ||
      oldDelegate.selected != selected;
}
