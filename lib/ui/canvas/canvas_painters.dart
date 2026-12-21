import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../../engine/board_controller.dart';
import '../../engine/ink_engine.dart';
import '../../engine/viewport_controller.dart';
import '../../models/stroke.dart';
import '../theme/board_theme.dart';

/// Shared helper to paint adaptive dot-grid / grid / ruled / blank backgrounds
/// on screen canvas AND export picture recorders.
void paintPaperBackground(
  ui.Canvas canvas,
  ui.Size size, {
  required PaperStyle style,
  required bool darkCanvas,
  required ui.Offset pan,
  required double scale,
}) {
  canvas.drawRect(
    ui.Offset.zero & size,
    ui.Paint()..color = BoardTheme.canvasBg(darkCanvas),
  );
  if (style == PaperStyle.blank) return;

  // Choose an adaptive spacing step in world coordinates so screen spacing stays comfortable.
  double step = 32.0;
  while (step * scale < 16.0) {
    step *= 2.0;
  }
  while (step * scale > 96.0) {
    step *= 0.5;
  }

  final leftWorld = -pan.dx / scale;
  final topWorld = -pan.dy / scale;
  final rightWorld = (size.width - pan.dx) / scale;
  final bottomWorld = (size.height - pan.dy) / scale;

  final startX = (leftWorld / step).floor() * step;
  final startY = (topWorld / step).floor() * step;

  final gridColor = BoardTheme.gridColor(darkCanvas);

  switch (style) {
    case PaperStyle.dotGrid:
      final screenRadius = (scale * 1.15).clamp(0.95, 2.1);
      final paint = ui.Paint()
        ..color = gridColor
        ..isAntiAlias = true
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = screenRadius * 2.0;
      final points = <ui.Offset>[];
      for (var wy = startY; wy <= bottomWorld + step; wy += step) {
        final sy = wy * scale + pan.dy;
        for (var wx = startX; wx <= rightWorld + step; wx += step) {
          final sx = wx * scale + pan.dx;
          points.add(ui.Offset(sx, sy));
        }
      }
      if (points.isNotEmpty) {
        canvas.drawPoints(ui.PointMode.points, points, paint);
      }
    case PaperStyle.grid:
      final majorStep = step * 4;
      final minorPaint = ui.Paint()
        ..color = BoardTheme.gridMinorColor(darkCanvas)
        ..strokeWidth = 1.0;
      final majorPaint = ui.Paint()
        ..color = gridColor
        ..strokeWidth = 1.0;
      for (var wx = startX; wx <= rightWorld + step; wx += step) {
        final sx = wx * scale + pan.dx;
        final isMajor = ((wx / majorStep) - (wx / majorStep).round()).abs() < 0.001;
        canvas.drawLine(
          ui.Offset(sx, 0),
          ui.Offset(sx, size.height),
          isMajor ? majorPaint : minorPaint,
        );
      }
      for (var wy = startY; wy <= bottomWorld + step; wy += step) {
        final sy = wy * scale + pan.dy;
        final isMajor = ((wy / majorStep) - (wy / majorStep).round()).abs() < 0.001;
        canvas.drawLine(
          ui.Offset(0, sy),
          ui.Offset(size.width, sy),
          isMajor ? majorPaint : minorPaint,
        );
      }
    case PaperStyle.ruled:
      final ruledStep = step * 1.25;
      final startRuledY = (topWorld / ruledStep).floor() * ruledStep;
      final linePaint = ui.Paint()
        ..color = gridColor.withValues(alpha: darkCanvas ? 0.7 : 0.85)
        ..strokeWidth = 1.0;
      for (var wy = startRuledY; wy <= bottomWorld + ruledStep; wy += ruledStep) {
        final sy = wy * scale + pan.dy;
        canvas.drawLine(ui.Offset(0, sy), ui.Offset(size.width, sy), linePaint);
      }
    case PaperStyle.blank:
      break;
  }
}

/// Static layer painter: renders paper background and all committed strokes.
/// Only repaints when [boardController] or [viewport] notifies (never during active stroke drawing).
class CommittedLayerPainter extends CustomPainter {
  CommittedLayerPainter({
    required this.controller,
    required this.viewport,
  }) : super(repaint: Listenable.merge([controller, viewport]));

  final BoardController controller;
  final ViewportController viewport;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    final doc = controller.document;
    paintPaperBackground(
      canvas,
      size,
      style: doc.paperStyle,
      darkCanvas: doc.darkCanvas,
      pan: viewport.pan,
      scale: viewport.scale,
    );

    if (doc.strokes.isEmpty) return;

    final visibleWorld = viewport.visibleWorldRect(size).inflate(24.0 / viewport.scale);

    canvas.save();
    canvas.translate(viewport.pan.dx, viewport.pan.dy);
    canvas.scale(viewport.scale, viewport.scale);

    for (final stroke in doc.strokes) {
      if (!visibleWorld.overlaps(stroke.bounds)) continue;
      final paint = InkEngine.buildPaint(stroke, darkCanvas: doc.darkCanvas);
      canvas.drawPath(stroke.outlinePath, paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CommittedLayerPainter oldDelegate) =>
      oldDelegate.controller != controller || oldDelegate.viewport != viewport;
}

/// Dynamic 120Hz layer painter: only draws the active in-progress stroke,
/// lasso path, or eraser cursor ring.
class ActiveLayerPainter extends CustomPainter {
  ActiveLayerPainter({
    required this.controller,
    required this.viewport,
  }) : super(
          repaint: Listenable.merge([
            controller.activeStroke,
            controller.eraserCursorWorld,
            controller.lassoPoints,
            viewport,
          ]),
        );

  final BoardController controller;
  final ViewportController viewport;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    final stroke = controller.activeStroke.value;
    final eraserWorld = controller.eraserCursorWorld.value;
    final lasso = controller.lassoPoints.value;
    if (stroke == null && eraserWorld == null && lasso.isEmpty) return;

    final dark = controller.document.darkCanvas;

    canvas.save();
    canvas.translate(viewport.pan.dx, viewport.pan.dy);
    canvas.scale(viewport.scale, viewport.scale);

    if (stroke != null && stroke.points.isNotEmpty) {
      final outline = InkEngine.buildOutlineData(stroke);
      final paint = InkEngine.buildPaint(stroke, darkCanvas: dark);
      canvas.drawPath(outline.path, paint);
    }

    if (lasso.length >= 2) {
      final path = ui.Path()..moveTo(lasso.first.dx, lasso.first.dy);
      for (var i = 1; i < lasso.length; i++) {
        path.lineTo(lasso[i].dx, lasso[i].dy);
      }
      final fillPaint = ui.Paint()
        ..color = BoardTheme.accent(dark).withValues(alpha: 0.08)
        ..style = ui.PaintingStyle.fill;
      canvas.drawPath(path, fillPaint);

      final dashPaint = ui.Paint()
        ..color = BoardTheme.accent(dark)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.6 / viewport.scale
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      _drawDashedPath(canvas, path, dashPaint, 7.0 / viewport.scale, 5.0 / viewport.scale);
    }

    if (eraserWorld != null) {
      final radius = controller.eraserSize / viewport.scale;
      final fill = ui.Paint()
        ..color = (dark ? const ui.Color(0x33FFFFFF) : const ui.Color(0x22000000))
        ..style = ui.PaintingStyle.fill;
      final ring = ui.Paint()
        ..color = (dark ? const ui.Color(0xCCFFFFFF) : const ui.Color(0x991C1C1E))
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.25 / viewport.scale;
      canvas.drawCircle(eraserWorld, radius, fill);
      canvas.drawCircle(eraserWorld, radius, ring);
    }

    canvas.restore();
  }

  static void _drawDashedPath(
    ui.Canvas canvas,
    ui.Path source,
    ui.Paint paint,
    double dashLength,
    double gapLength,
  ) {
    final safeDash = math.max(1.0, dashLength);
    final safeGap = math.max(1.0, gapLength);
    for (final metric in source.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + safeDash, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + safeGap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant ActiveLayerPainter oldDelegate) =>
      oldDelegate.controller != controller || oldDelegate.viewport != viewport;
}

/// Lightweight vector thumbnail painter for the boards gallery grid.
class BoardThumbnailPainter extends CustomPainter {
  BoardThumbnailPainter({
    required this.strokes,
    required this.paperStyle,
    required this.darkCanvas,
  });

  final List<Stroke> strokes;
  final PaperStyle paperStyle;
  final bool darkCanvas;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    canvas.save();
    canvas.clipRect(ui.Offset.zero & size);

    paintPaperBackground(
      canvas,
      size,
      style: paperStyle == PaperStyle.blank ? PaperStyle.blank : PaperStyle.dotGrid,
      darkCanvas: darkCanvas,
      pan: ui.Offset.zero,
      scale: 0.45,
    );

    if (strokes.isEmpty) {
      canvas.restore();
      return;
    }

    var bounds = strokes.first.bounds;
    for (var i = 1; i < strokes.length; i++) {
      bounds = bounds.expandToInclude(strokes[i].bounds);
    }
    if (bounds.isEmpty) {
      canvas.restore();
      return;
    }

    const pad = 16.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final scale = math.min(
      availW / math.max(1.0, bounds.width),
      availH / math.max(1.0, bounds.height),
    ).clamp(0.02, 2.0);
    final dx = size.width * 0.5 - bounds.center.dx * scale;
    final dy = size.height * 0.5 - bounds.center.dy * scale;

    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    for (final stroke in strokes) {
      final paint = InkEngine.buildPaint(stroke, darkCanvas: darkCanvas);
      canvas.drawPath(stroke.outlinePath, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BoardThumbnailPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.paperStyle != paperStyle ||
      oldDelegate.darkCanvas != darkCanvas;
}
