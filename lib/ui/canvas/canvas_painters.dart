import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../../engine/alignment_guides.dart';
import '../../engine/board_controller.dart';
import '../../engine/ink_engine.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board_item.dart';
import '../../models/ruler_state.dart';
import '../../models/stroke.dart';
import '../../storage/board_repository.dart';
import '../../storage/image_cache_manager.dart';
import '../theme/board_theme.dart';
import 'item_painter.dart';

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
      final cols = ((rightWorld + step - startX) / step).floor() + 1;
      final rows = ((bottomWorld + step - startY) / step).floor() + 1;
      if (cols > 0 && rows > 0) {
        final total = cols * rows;
        final raw = Float32List(total * 2);
        var idx = 0;
        for (var r = 0; r < rows; r++) {
          final sy = (startY + r * step) * scale + pan.dy;
          for (var c = 0; c < cols; c++) {
            raw[idx++] = (startX + c * step) * scale + pan.dx;
            raw[idx++] = sy;
          }
        }
        canvas.drawRawPoints(ui.PointMode.points, raw, paint);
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

/// Static layer painter: spatially culled paper background + z-ordered items & strokes.
class CommittedLayerPainter extends CustomPainter {
  CommittedLayerPainter({
    required this.controller,
    required this.viewport,
    this.imageCache,
    this.repository,
  }) : super(
          repaint: Listenable.merge([
            controller,
            viewport,
            ?imageCache,
          ]),
        );

  final BoardController controller;
  final ViewportController viewport;
  final ImageCacheManager? imageCache;
  final BoardRepository? repository;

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

    if (doc.strokes.isEmpty && doc.items.isEmpty) return;

    final visibleWorld =
        viewport.visibleWorldRect(size).inflate(32.0 / viewport.scale);
    final visibleItems = controller.queryVisibleItems(visibleWorld);
    final visibleStrokes = controller.queryVisibleStrokes(visibleWorld);
    if (visibleItems.isEmpty && visibleStrokes.isEmpty) return;

    final editingId = controller.editingItemId;

    canvas.save();
    canvas.translate(viewport.pan.dx, viewport.pan.dy);
    canvas.scale(viewport.scale, viewport.scale);

    // Draw spatially culled entries merged strictly by zIndex.
    final entries = <({int z, int order, Stroke? stroke, BoardItem? item})>[];
    var seq = 0;
    for (final item in visibleItems) {
      entries.add((z: item.zIndex, order: seq++, stroke: null, item: item));
    }
    for (final stroke in visibleStrokes) {
      entries.add((z: stroke.zIndex, order: seq++, stroke: stroke, item: null));
    }
    entries.sort((a, b) {
      final cmp = a.z.compareTo(b.z);
      return cmp != 0 ? cmp : a.order.compareTo(b.order);
    });

    for (final entry in entries) {
      final item = entry.item;
      if (item != null) {
        ItemPainter.paintItem(
          canvas,
          item,
          darkCanvas: doc.darkCanvas,
          viewportScale: viewport.scale,
          isEditing: item.id == editingId,
          imageCache: imageCache,
          repository: repository,
        );
      } else {
        final stroke = entry.stroke!;
        final paint = InkEngine.buildPaint(stroke, darkCanvas: doc.darkCanvas);
        canvas.drawPath(stroke.outlinePath, paint);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CommittedLayerPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.viewport != viewport ||
      oldDelegate.imageCache != imageCache ||
      oldDelegate.repository != repository;
}

/// Dynamic 120Hz overlay painter: incremental active stroke, shape snap preview,
/// lasso, marquee selection box, alignment guides, connector draft, ruler, hover cursor, eraser ring.
class ActiveLayerPainter extends CustomPainter {
  ActiveLayerPainter({
    required this.controller,
    required this.viewport,
  }) : super(
          repaint: Listenable.merge([
            controller.activeStroke,
            controller.activeStrokePath,
            controller.snappedShapePreview,
            controller.eraserCursorWorld,
            controller.lassoPoints,
            controller.marqueeRectWorld,
            controller.alignmentGuides,
            controller.activeConnectorDraft,
            controller.hoverCursorWorld,
            controller.rulerState,
            viewport,
          ]),
        );

  final BoardController controller;
  final ViewportController viewport;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    final stroke = controller.activeStroke.value;
    final livePath = controller.activeStrokePath.value;
    final snapped = controller.snappedShapePreview.value;
    final eraserWorld = controller.eraserCursorWorld.value;
    final lasso = controller.lassoPoints.value;
    final marquee = controller.marqueeRectWorld.value;
    final guides = controller.alignmentGuides.value;
    final connDraft = controller.activeConnectorDraft.value;
    final hoverWorld = controller.hoverCursorWorld.value;
    final ruler = controller.rulerState.value;

    if (stroke == null &&
        snapped == null &&
        eraserWorld == null &&
        lasso.isEmpty &&
        marquee == null &&
        guides.isEmpty &&
        connDraft == null &&
        hoverWorld == null &&
        !ruler.visible) {
      return;
    }

    final dark = controller.document.darkCanvas;
    final accent = BoardTheme.accent(dark);
    final invScale = 1.0 / viewport.scale;

    canvas.save();
    canvas.translate(viewport.pan.dx, viewport.pan.dy);
    canvas.scale(viewport.scale, viewport.scale);

    // 1. Live stroke (or Hold-to-Shape crisp vector preview).
    if (snapped != null) {
      final glowPaint = ui.Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = (stroke?.size ?? 3.0) + 8.0 * invScale
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      canvas.drawPath(snapped.previewPath, glowPaint);
      final shapePaint = ui.Paint()
        ..color = ui.Color(stroke?.colorValue ?? controller.colorValue)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = (stroke?.size ?? 2.8).clamp(1.8, 12.0)
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      canvas.drawPath(snapped.previewPath, shapePaint);
    } else if (stroke != null && stroke.points.isNotEmpty) {
      final paint = InkEngine.buildPaint(stroke, darkCanvas: dark);
      final path = livePath ?? InkEngine.buildOutlineData(stroke).path;
      canvas.drawPath(path, paint);
    }

    // 2. Smart alignment guides & spacing indicators.
    if (guides.isNotEmpty) {
      final guidePaint = ui.Paint()
        ..color = const ui.Color(0xFFFF2D55)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.15 * invScale;
      for (final g in guides) {
        if (g.axis == GuideAxis.vertical) {
          canvas.drawLine(
            ui.Offset(g.position, g.spanStart),
            ui.Offset(g.position, g.spanEnd),
            guidePaint,
          );
          if (g.isSpacing) {
            canvas.drawLine(
              ui.Offset(g.position - 5 * invScale, g.spanStart),
              ui.Offset(g.position + 5 * invScale, g.spanStart),
              guidePaint,
            );
            canvas.drawLine(
              ui.Offset(g.position - 5 * invScale, g.spanEnd),
              ui.Offset(g.position + 5 * invScale, g.spanEnd),
              guidePaint,
            );
          }
        } else {
          canvas.drawLine(
            ui.Offset(g.spanStart, g.position),
            ui.Offset(g.spanEnd, g.position),
            guidePaint,
          );
          if (g.isSpacing) {
            canvas.drawLine(
              ui.Offset(g.spanStart, g.position - 5 * invScale),
              ui.Offset(g.spanStart, g.position + 5 * invScale),
              guidePaint,
            );
            canvas.drawLine(
              ui.Offset(g.spanEnd, g.position - 5 * invScale),
              ui.Offset(g.spanEnd, g.position + 5 * invScale),
              guidePaint,
            );
          }
        }
      }
    }

    // 3. Marquee box selection rectangle.
    if (marquee != null && !marquee.isEmpty) {
      canvas.drawRect(
        marquee,
        ui.Paint()
          ..color = accent.withValues(alpha: 0.10)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawRect(
        marquee,
        ui.Paint()
          ..color = accent
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.2 * invScale,
      );
    }

    // 4. Active connector drag draft.
    if (connDraft != null) {
      final linePaint = ui.Paint()
        ..color = accent
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 2.2 * invScale
        ..strokeCap = ui.StrokeCap.round;
      canvas.drawLine(connDraft.start, connDraft.end, linePaint);
      canvas.drawCircle(
        connDraft.start,
        5.0 * invScale,
        ui.Paint()..color = accent,
      );
      canvas.drawCircle(
        connDraft.end,
        connDraft.targetItemId != null ? 8.0 * invScale : 5.0 * invScale,
        ui.Paint()
          ..color = connDraft.targetItemId != null
              ? const ui.Color(0xFF34C759)
              : accent,
      );
    }

    // 5. Lasso freeform dashed loop.
    if (lasso.length >= 2) {
      final path = ui.Path()..moveTo(lasso.first.dx, lasso.first.dy);
      for (var i = 1; i < lasso.length; i++) {
        path.lineTo(lasso[i].dx, lasso[i].dy);
      }
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = accent.withValues(alpha: 0.08)
          ..style = ui.PaintingStyle.fill,
      );
      final dashPaint = ui.Paint()
        ..color = accent
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.6 * invScale
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round;
      _drawDashedPath(canvas, path, dashPaint, 7.0 * invScale, 5.0 * invScale);
    }

    // 6. Virtual ruler with tick marks and live degree badge.
    if (ruler.visible) {
      _paintRuler(canvas, ruler, dark: dark, invScale: invScale, accent: accent);
    }

    // 7. Hover stylus/nib preview ring.
    if (hoverWorld != null && eraserWorld == null && controller.isPenToolActive) {
      final r = math.max(2.0, controller.activeStrokeSize * 0.5);
      canvas.drawCircle(
        hoverWorld,
        r + 2.0 * invScale,
        ui.Paint()
          ..color = accent.withValues(alpha: 0.45)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.0 * invScale,
      );
      canvas.drawCircle(
        hoverWorld,
        r,
        ui.Paint()
          ..color = ui.Color(controller.colorValue).withValues(alpha: 0.25),
      );
    }

    // 8. Eraser ring cursor.
    if (eraserWorld != null) {
      final radius = controller.eraserSize * invScale;
      canvas.drawCircle(
        eraserWorld,
        radius,
        ui.Paint()
          ..color = (dark ? const ui.Color(0x33FFFFFF) : const ui.Color(0x22000000))
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawCircle(
        eraserWorld,
        radius,
        ui.Paint()
          ..color = (dark ? const ui.Color(0xCCFFFFFF) : const ui.Color(0x991C1C1E))
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.25 * invScale,
      );
    }

    canvas.restore();
  }

  static void _paintRuler(
    ui.Canvas canvas,
    RulerState ruler, {
    required bool dark,
    required double invScale,
    required ui.Color accent,
  }) {
    canvas.save();
    canvas.translate(ruler.center.dx, ruler.center.dy);
    canvas.rotate(ruler.angleRad);

    final rect = ui.Rect.fromCenter(
      center: ui.Offset.zero,
      width: ruler.length,
      height: ruler.thickness,
    );
    final rr = ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(8.0 * invScale));
    canvas.drawRRect(
      rr,
      ui.Paint()
        ..color = dark ? const ui.Color(0xB823262F) : const ui.Color(0xCCF7F8FB),
    );
    canvas.drawRRect(
      rr,
      ui.Paint()
        ..color = accent.withValues(alpha: 0.55)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.2 * invScale,
    );

    // Tick marks along top and bottom edges.
    final tickPaint = ui.Paint()
      ..color = dark ? const ui.Color(0xAAE5E5EA) : const ui.Color(0x881C1C1E)
      ..strokeWidth = 1.0 * invScale;
    final halfL = ruler.length * 0.5;
    final step = 10.0 * invScale;
    var i = 0;
    for (var x = -halfL + 16 * invScale; x < halfL - 16 * invScale; x += step) {
      final isMajor = i % 5 == 0;
      final tickLen = (isMajor ? 10.0 : 5.0) * invScale;
      canvas.drawLine(
        ui.Offset(x, rect.top),
        ui.Offset(x, rect.top + tickLen),
        tickPaint,
      );
      canvas.drawLine(
        ui.Offset(x, rect.bottom - tickLen),
        ui.Offset(x, rect.bottom),
        tickPaint,
      );
      i++;
    }

    // Rotation end handles.
    for (final endX in [rect.left + 12 * invScale, rect.right - 12 * invScale]) {
      canvas.drawCircle(
        ui.Offset(endX, 0),
        6.0 * invScale,
        ui.Paint()..color = accent.withValues(alpha: 0.75),
      );
    }

    // Degree readout badge centered on ruler.
    final deg = ruler.angleDegrees.round();
    final tp = TextPainter(
      text: TextSpan(
        text: '$deg°',
        style: TextStyle(
          fontSize: 11.5 * invScale,
          fontWeight: FontWeight.w600,
          color: dark ? const ui.Color(0xFFF5F5F7) : const ui.Color(0xFF1C1C1E),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, ui.Offset(-tp.width * 0.5, -tp.height * 0.5));
    tp.dispose();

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

/// Lightweight vector thumbnail painter rendering both strokes and board items.
class BoardThumbnailPainter extends CustomPainter {
  BoardThumbnailPainter({
    required this.strokes,
    this.items = const [],
    required this.paperStyle,
    required this.darkCanvas,
  });

  final List<Stroke> strokes;
  final List<BoardItem> items;
  final PaperStyle paperStyle;
  final bool darkCanvas;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    canvas.save();
    canvas.clipRect(ui.Offset.zero & size);

    paintPaperBackground(
      canvas,
      size,
      style: paperStyle == PaperStyle.blank
          ? PaperStyle.blank
          : PaperStyle.dotGrid,
      darkCanvas: darkCanvas,
      pan: ui.Offset.zero,
      scale: 0.45,
    );

    if (strokes.isEmpty && items.isEmpty) {
      canvas.restore();
      return;
    }

    ui.Rect? bounds;
    for (final s in strokes) {
      bounds = bounds == null ? s.bounds : bounds.expandToInclude(s.bounds);
    }
    for (final item in items) {
      final b = item.bounds;
      if (!b.isEmpty) {
        bounds = bounds == null ? b : bounds.expandToInclude(b);
      }
    }
    if (bounds == null || bounds.isEmpty) {
      canvas.restore();
      return;
    }

    const pad = 16.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final scale = math
        .min(
          availW / math.max(1.0, bounds.width),
          availH / math.max(1.0, bounds.height),
        )
        .clamp(0.02, 2.0);
    final dx = size.width * 0.5 - bounds.center.dx * scale;
    final dy = size.height * 0.5 - bounds.center.dy * scale;

    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    for (final item in items) {
      ItemPainter.paintItem(
        canvas,
        item,
        darkCanvas: darkCanvas,
        viewportScale: scale,
        isEditing: false,
      );
    }
    for (final stroke in strokes) {
      final paint = InkEngine.buildPaint(stroke, darkCanvas: darkCanvas);
      canvas.drawPath(stroke.outlinePath, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BoardThumbnailPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.items != items ||
      oldDelegate.paperStyle != paperStyle ||
      oldDelegate.darkCanvas != darkCanvas;
}
