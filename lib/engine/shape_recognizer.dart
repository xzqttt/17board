import 'dart:math' as math;
import 'dart:ui' as ui;

import '../models/board_item.dart';
import '../models/stroke.dart';

enum RecognizedKind { line, arrow, ellipse, rectangle, triangle }

class RecognizedShapeResult {
  const RecognizedShapeResult({
    required this.kind,
    required this.bounds,
    required this.start,
    required this.end,
    required this.previewPath,
  });

  final RecognizedKind kind;
  final ui.Rect bounds;
  final ui.Offset start;
  final ui.Offset end;
  final ui.Path previewPath;

  BoardItem toBoardItem({
    required String id,
    required int colorValue,
    required double strokeWidth,
    required int nowMs,
    int zIndex = 0,
  }) {
    final safeW = strokeWidth.clamp(1.5, 16.0);
    if (kind == RecognizedKind.line || kind == RecognizedKind.arrow) {
      return ConnectorItem(
        id: id,
        startX: start.dx,
        startY: start.dy,
        endX: end.dx,
        endY: end.dy,
        style: ConnectorStyle.straight,
        startCap: ConnectorEndpointStyle.none,
        endCap: kind == RecognizedKind.arrow
            ? ConnectorEndpointStyle.arrow
            : ConnectorEndpointStyle.none,
        strokeColorValue: colorValue,
        strokeWidth: safeW,
        zIndex: zIndex,
        createdAtMs: nowMs,
        updatedAtMs: nowMs,
      );
    }
    final shapeKind = switch (kind) {
      RecognizedKind.ellipse => ShapeKind.ellipse,
      RecognizedKind.rectangle => ShapeKind.rectangle,
      RecognizedKind.triangle => ShapeKind.triangle,
      RecognizedKind.line || RecognizedKind.arrow => ShapeKind.rectangle,
    };
    return ShapeItem(
      id: id,
      x: bounds.left,
      y: bounds.top,
      width: math.max(24.0, bounds.width),
      height: math.max(24.0, bounds.height),
      shapeKind: shapeKind,
      fillColorValue: 0x00000000,
      strokeColorValue: colorValue,
      strokeWidth: safeW,
      cornerRadius: 0.0,
      zIndex: zIndex,
      createdAtMs: nowMs,
      updatedAtMs: nowMs,
    );
  }
}

/// Hold-to-Shape recognizer converting hand-drawn lines, arrows, circles,
/// rectangles, and triangles into crisp vector [BoardItem]s.
class ShapeRecognizer {
  const ShapeRecognizer._();

  static RecognizedShapeResult? recognize(
    List<StrokePoint> points, {
    required double scale,
  }) {
    if (points.length < 5) return null;
    final pts = points.map((p) => p.offset).toList(growable: false);

    var minX = pts.first.dx;
    var minY = pts.first.dy;
    var maxX = minX;
    var maxY = minY;
    var perimeter = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
      if (i > 0) perimeter += (p - pts[i - 1]).distance;
    }

    final bounds = ui.Rect.fromLTRB(minX, minY, maxX, maxY);
    final minWorldDim = 22.0 / math.max(0.2, scale);
    if (perimeter < minWorldDim * 1.4 ||
        (bounds.width < minWorldDim && bounds.height < minWorldDim)) {
      return null;
    }

    final closeDist = (pts.last - pts.first).distance;

    // 1. Open strokes -> Line or Arrow.
    if (closeDist > perimeter * 0.30) {
      final arrowResult = _tryRecognizeArrow(pts, perimeter);
      if (arrowResult != null) return arrowResult;

      final lineResult = _tryRecognizeLine(pts, closeDist);
      if (lineResult != null) return lineResult;
      return null;
    }

    // 2. Closed strokes -> Ellipse, Triangle, or Rectangle.
    if (closeDist < perimeter * 0.25 &&
        bounds.width >= minWorldDim * 0.8 &&
        bounds.height >= minWorldDim * 0.8) {
      final closed = [...pts, pts.first];
      final simplified = _rdp(closed, math.max(4.0 / scale, bounds.longestSide * 0.08));
      // Drop duplicated closing vertex.
      final verts = simplified.length > 1 &&
              (simplified.last - simplified.first).distance < bounds.longestSide * 0.12
          ? simplified.sublist(0, simplified.length - 1)
          : simplified;

      // Test ellipse circularity first when vertex count is large or rounded.
      final ellipseVariance = _ellipseFitVariance(pts, bounds);
      if (ellipseVariance < 0.14 && verts.length != 3) {
        // Distinguish crisp axis-aligned rectangle from ellipse.
        final rectFit = _isRectangleLike(verts, bounds);
        if (verts.length == 4 && rectFit) {
          return _makeBoxResult(RecognizedKind.rectangle, bounds);
        }
        return _makeEllipseResult(bounds);
      }

      if (verts.length == 3) {
        return _makeTriangleResult(bounds);
      }
      if (verts.length == 4 && _isRectangleLike(verts, bounds)) {
        return _makeBoxResult(RecognizedKind.rectangle, bounds);
      }
      if (ellipseVariance < 0.18) {
        return _makeEllipseResult(bounds);
      }
    }

    return null;
  }

  static ui.Offset _snapLineEnd(ui.Offset start, ui.Offset end) {
    final d = end - start;
    final len = d.distance;
    if (len < 1e-4) return end;
    final angle = math.atan2(d.dy, d.dx);
    const step = math.pi / 4.0;
    final nearest = (angle / step).round() * step;
    if ((angle - nearest).abs() <= 6.0 * math.pi / 180.0) {
      return start + ui.Offset(math.cos(nearest) * len, math.sin(nearest) * len);
    }
    return end;
  }

  static RecognizedShapeResult? _tryRecognizeLine(
    List<ui.Offset> pts,
    double span,
  ) {
    if (span < 1e-4) return null;
    final start = pts.first;
    final end = pts.last;
    var maxDist = 0.0;
    for (var i = 1; i < pts.length - 1; i++) {
      final d = _distToSegment(pts[i], start, end);
      if (d > maxDist) maxDist = d;
    }
    if (maxDist / span >= 0.06) return null;
    final snappedEnd = _snapLineEnd(start, end);
    final path = ui.Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(snappedEnd.dx, snappedEnd.dy);
    return RecognizedShapeResult(
      kind: RecognizedKind.line,
      bounds: ui.Rect.fromPoints(start, snappedEnd),
      start: start,
      end: snappedEnd,
      previewPath: path,
    );
  }

  static RecognizedShapeResult? _tryRecognizeArrow(
    List<ui.Offset> pts,
    double perimeter,
  ) {
    if (pts.length < 10) return null;
    // Split off the trailing ~30% as potential arrowhead hook.
    final splitMin = (pts.length * 0.55).round();
    final splitMax = (pts.length * 0.88).round();
    var tipIndex = -1;
    var maxFromStart = 0.0;
    for (var i = splitMin; i <= splitMax; i++) {
      final dist = (pts[i] - pts.first).distance;
      if (dist > maxFromStart) {
        maxFromStart = dist;
        tipIndex = i;
      }
    }
    if (tipIndex <= 2 || tipIndex >= pts.length - 2) return null;
    final tailLen = (pts.last - pts[tipIndex]).distance;
    if (tailLen < maxFromStart * 0.08 || tailLen > maxFromStart * 0.45) {
      return null;
    }
    // Check shaft straightness.
    final shaftStart = pts.first;
    final shaftTip = pts[tipIndex];
    var shaftMaxErr = 0.0;
    for (var i = 1; i < tipIndex; i++) {
      final d = _distToSegment(pts[i], shaftStart, shaftTip);
      if (d > shaftMaxErr) shaftMaxErr = d;
    }
    if (shaftMaxErr / math.max(1.0, maxFromStart) > 0.08) return null;
    // Confirm the hook doubles back toward the shaft start (>105° turn).
    final vShaft = shaftTip - shaftStart;
    final vHook = pts.last - shaftTip;
    final denom = vShaft.distance * vHook.distance;
    if (denom < 1e-5) return null;
    final cosAngle = (vShaft.dx * vHook.dx + vShaft.dy * vHook.dy) / denom;
    if (cosAngle > -0.25) return null;
    if (perimeter < maxFromStart * 1.08) return null;

    final snappedEnd = _snapLineEnd(shaftStart, shaftTip);
    final path = _buildArrowPreviewPath(shaftStart, snappedEnd);
    return RecognizedShapeResult(
      kind: RecognizedKind.arrow,
      bounds: ui.Rect.fromPoints(shaftStart, snappedEnd),
      start: shaftStart,
      end: snappedEnd,
      previewPath: path,
    );
  }

  static ui.Path _buildArrowPreviewPath(ui.Offset start, ui.Offset end) {
    final path = ui.Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(end.dx, end.dy);
    final d = end - start;
    final len = d.distance;
    if (len > 1e-4) {
      final dir = d / len;
      final n = ui.Offset(-dir.dy, dir.dx);
      const headLen = 14.0;
      const headW = 7.0;
      final left = end - dir * headLen + n * headW;
      final right = end - dir * headLen - n * headW;
      path
        ..moveTo(left.dx, left.dy)
        ..lineTo(end.dx, end.dy)
        ..lineTo(right.dx, right.dy);
    }
    return path;
  }

  static double _ellipseFitVariance(List<ui.Offset> pts, ui.Rect bounds) {
    final rx = math.max(1.0, bounds.width * 0.5);
    final ry = math.max(1.0, bounds.height * 0.5);
    final c = bounds.center;
    var sum = 0.0;
    var sumSq = 0.0;
    for (final p in pts) {
      final nx = (p.dx - c.dx) / rx;
      final ny = (p.dy - c.dy) / ry;
      final r = math.sqrt(nx * nx + ny * ny);
      sum += r;
      sumSq += r * r;
    }
    final mean = sum / pts.length;
    final variance = math.max(0.0, sumSq / pts.length - mean * mean);
    return math.sqrt(variance) + (mean - 1.0).abs() * 0.5;
  }

  static bool _isRectangleLike(List<ui.Offset> verts, ui.Rect bounds) {
    if (verts.length != 4) return false;
    var cornerOk = 0;
    for (var i = 0; i < 4; i++) {
      final prev = verts[(i + 3) % 4];
      final curr = verts[i];
      final next = verts[(i + 1) % 4];
      final a = prev - curr;
      final b = next - curr;
      final denom = a.distance * b.distance;
      if (denom < 1e-4) return false;
      final cosTheta = ((a.dx * b.dx + a.dy * b.dy) / denom).abs();
      if (cosTheta < 0.38) cornerOk++;
    }
    return cornerOk >= 3 && bounds.width > 10 && bounds.height > 10;
  }

  static RecognizedShapeResult _makeEllipseResult(ui.Rect bounds) {
    final path = ui.Path()..addOval(bounds);
    return RecognizedShapeResult(
      kind: RecognizedKind.ellipse,
      bounds: bounds,
      start: bounds.topLeft,
      end: bounds.bottomRight,
      previewPath: path,
    );
  }

  static RecognizedShapeResult _makeBoxResult(RecognizedKind kind, ui.Rect bounds) {
    final path = ui.Path()..addRect(bounds);
    return RecognizedShapeResult(
      kind: kind,
      bounds: bounds,
      start: bounds.topLeft,
      end: bounds.bottomRight,
      previewPath: path,
    );
  }

  static RecognizedShapeResult _makeTriangleResult(ui.Rect bounds) {
    final path = ui.Path()
      ..moveTo(bounds.center.dx, bounds.top)
      ..lineTo(bounds.right, bounds.bottom)
      ..lineTo(bounds.left, bounds.bottom)
      ..close();
    return RecognizedShapeResult(
      kind: RecognizedKind.triangle,
      bounds: bounds,
      start: bounds.topLeft,
      end: bounds.bottomRight,
      previewPath: path,
    );
  }

  static List<ui.Offset> _rdp(List<ui.Offset> pts, double epsilon) {
    if (pts.length <= 2) return pts;
    var maxDist = 0.0;
    var index = 0;
    for (var i = 1; i < pts.length - 1; i++) {
      final d = _distToSegment(pts[i], pts.first, pts.last);
      if (d > maxDist) {
        maxDist = d;
        index = i;
      }
    }
    if (maxDist > epsilon) {
      final left = _rdp(pts.sublist(0, index + 1), epsilon);
      final right = _rdp(pts.sublist(index), epsilon);
      return [...left.sublist(0, left.length - 1), ...right];
    }
    return [pts.first, pts.last];
  }

  static double _distToSegment(ui.Offset p, ui.Offset a, ui.Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq < 1e-8) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx) + ((p.dy - a.dy) * ab.dy)) / lenSq;
    final proj = ui.Offset(
      a.dx + ab.dx * t.clamp(0.0, 1.0),
      a.dy + ab.dy * t.clamp(0.0, 1.0),
    );
    return (p - proj).distance;
  }
}
