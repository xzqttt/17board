import 'dart:math' as math;
import 'dart:ui' as ui;

import '../models/stroke.dart';

/// Shortest distance from [point] to line segment [a]-[b].
double distancePointToSegment(ui.Offset point, ui.Offset a, ui.Offset b) {
  final ab = b - a;
  final abLenSq = ab.dx * ab.dx + ab.dy * ab.dy;
  if (abLenSq < 1e-8) {
    return (point - a).distance;
  }
  final t = (((point.dx - a.dx) * ab.dx) + ((point.dy - a.dy) * ab.dy)) / abLenSq;
  final clampedT = t.clamp(0.0, 1.0);
  final proj = ui.Offset(a.dx + ab.dx * clampedT, a.dy + ab.dy * clampedT);
  return (point - proj).distance;
}

/// Fast AABB-pruned stroke hit test in world coordinates.
bool hitTestStroke(Stroke stroke, ui.Offset worldPoint, double radius) {
  final pad = radius + stroke.size * 0.6;
  if (!stroke.bounds.inflate(pad).contains(worldPoint)) return false;
  final pts = stroke.points;
  if (pts.isEmpty) return false;
  if (pts.length == 1) {
    return (pts.first.offset - worldPoint).distance <= pad;
  }
  for (var i = 0; i < pts.length - 1; i++) {
    if (distancePointToSegment(worldPoint, pts[i].offset, pts[i + 1].offset) <=
        pad) {
      return true;
    }
  }
  return false;
}

/// Splits [stroke] into 0..N sub-strokes by cutting away segments intersecting
/// the eraser circle centered at [worldCenter] with radius [radius].
///
/// If the eraser does not intersect [stroke], returns `null` (caller keeps the
/// original instance untouched).
List<Stroke>? splitStrokeByEraser(
  Stroke stroke,
  ui.Offset worldCenter,
  double radius,
  String Function() idGenerator,
) {
  final effectiveRadius = radius + stroke.size * 0.35;
  if (!stroke.bounds.inflate(effectiveRadius + 2).contains(worldCenter)) {
    return null;
  }

  final pts = stroke.points;
  if (pts.isEmpty) return null;

  if (pts.length == 1) {
    if ((pts.first.offset - worldCenter).distance <= effectiveRadius) {
      return const [];
    }
    return null;
  }

  final segments = <List<StrokePoint>>[];
  var current = <StrokePoint>[];
  var modified = false;

  bool inside(StrokePoint p) =>
      (p.offset - worldCenter).distance <= effectiveRadius;

  void flushCurrent() {
    if (current.length >= 2) {
      segments.add(current);
    } else if (current.length == 1 && !modified) {
      segments.add(current);
    }
    current = <StrokePoint>[];
  }

  for (var i = 0; i < pts.length - 1; i++) {
    final a = pts[i];
    final b = pts[i + 1];
    final aIn = inside(a);
    final bIn = inside(b);

    if (aIn && bIn) {
      modified = true;
      flushCurrent();
      continue;
    }

    if (!aIn && !bIn) {
      // Check if segment passes straight through the eraser circle.
      final hits = _segmentCircleIntersections(
        a.offset,
        b.offset,
        worldCenter,
        effectiveRadius,
      );
      if (hits != null) {
        modified = true;
        final (t1, t2) = hits;
        if (current.isEmpty) current.add(a);
        if (t1 > 0.02) {
          current.add(_lerpPoint(a, b, t1));
        }
        flushCurrent();
        if (t2 < 0.98) {
          current.add(_lerpPoint(a, b, t2));
        }
        current.add(b);
      } else {
        if (current.isEmpty) current.add(a);
        current.add(b);
      }
      continue;
    }

    // Exactly one endpoint inside circle.
    modified = true;
    final hits = _segmentCircleIntersections(
      a.offset,
      b.offset,
      worldCenter,
      effectiveRadius,
    );
    if (!aIn && bIn) {
      if (current.isEmpty) current.add(a);
      if (hits != null && hits.$1 > 0.02) {
        current.add(_lerpPoint(a, b, hits.$1));
      }
      flushCurrent();
    } else {
      // aIn && !bIn
      flushCurrent();
      if (hits != null && hits.$2 < 0.98) {
        current.add(_lerpPoint(a, b, hits.$2));
      }
      current.add(b);
    }
  }
  flushCurrent();

  if (!modified) return null;

  return segments
      .where((seg) => seg.length >= 2)
      .map(
        (seg) => Stroke(
          id: idGenerator(),
          tool: stroke.tool,
          colorValue: stroke.colorValue,
          size: stroke.size,
          opacity: stroke.opacity,
          points: seg,
          createdAtMs: stroke.createdAtMs,
        ),
      )
      .toList(growable: false);
}

/// Returns entry/exit parameters `(t1, t2)` in `[0, 1]` where segment `a->b`
/// intersects the circle `(center, radius)`, or `null` if disjoint.
(double, double)? _segmentCircleIntersections(
  ui.Offset a,
  ui.Offset b,
  ui.Offset center,
  double radius,
) {
  final d = b - a;
  final f = a - center;
  final qa = d.dx * d.dx + d.dy * d.dy;
  if (qa < 1e-8) return null;
  final qb = 2.0 * (f.dx * d.dx + f.dy * d.dy);
  final qc = (f.dx * f.dx + f.dy * f.dy) - radius * radius;
  final disc = qb * qb - 4.0 * qa * qc;
  if (disc < 0) return null;
  final sqrtDisc = math.sqrt(disc);
  final rawT1 = (-qb - sqrtDisc) / (2.0 * qa);
  final rawT2 = (-qb + sqrtDisc) / (2.0 * qa);
  if (rawT2 < 0.0 || rawT1 > 1.0) return null;
  return (rawT1.clamp(0.0, 1.0), rawT2.clamp(0.0, 1.0));
}

StrokePoint _lerpPoint(StrokePoint a, StrokePoint b, double t) {
  return StrokePoint(
    x: a.x + (b.x - a.x) * t,
    y: a.y + (b.y - a.y) * t,
    pressure: a.pressure + (b.pressure - a.pressure) * t,
    tilt: a.tilt + (b.tilt - a.tilt) * t,
    timestampMs: (a.timestampMs + (b.timestampMs - a.timestampMs) * t).round(),
  );
}

/// Ray-casting point-in-polygon check.
bool isPointInPolygon(ui.Offset point, List<ui.Offset> polygon) {
  if (polygon.length < 3) return false;
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final pi = polygon[i];
    final pj = polygon[j];
    final intersects = ((pi.dy > point.dy) != (pj.dy > point.dy)) &&
        (point.dx <
            (pj.dx - pi.dx) * (point.dy - pi.dy) / ((pj.dy - pi.dy) + 0.0) +
                pi.dx);
    if (intersects) inside = !inside;
  }
  return inside;
}

/// Returns IDs of strokes selected by [lassoWorldPoints].
Set<String> selectStrokesByLasso(
  List<Stroke> strokes,
  List<ui.Offset> lassoWorldPoints,
) {
  if (lassoWorldPoints.length < 3) return <String>{};
  var minX = lassoWorldPoints.first.dx;
  var minY = lassoWorldPoints.first.dy;
  var maxX = minX;
  var maxY = minY;
  for (var i = 1; i < lassoWorldPoints.length; i++) {
    final p = lassoWorldPoints[i];
    if (p.dx < minX) minX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy > maxY) maxY = p.dy;
  }
  final lassoBounds = ui.Rect.fromLTRB(minX, minY, maxX, maxY);

  final selected = <String>{};
  for (final stroke in strokes) {
    if (!lassoBounds.overlaps(stroke.bounds)) continue;
    final pts = stroke.points;
    if (pts.isEmpty) continue;
    if (isPointInPolygon(stroke.bounds.center, lassoWorldPoints)) {
      selected.add(stroke.id);
      continue;
    }
    var insideCount = 0;
    final stride = math.max(1, pts.length ~/ 24);
    var sampled = 0;
    for (var i = 0; i < pts.length; i += stride) {
      sampled++;
      if (isPointInPolygon(pts[i].offset, lassoWorldPoints)) {
        insideCount++;
      }
    }
    if (sampled > 0 && insideCount / sampled >= 0.4) {
      selected.add(stroke.id);
    }
  }
  return selected;
}

/// Computes union bounding rect of all strokes (or null when empty).
ui.Rect? computeAllStrokesBounds(List<Stroke> strokes) {
  if (strokes.isEmpty) return null;
  var bounds = strokes.first.bounds;
  for (var i = 1; i < strokes.length; i++) {
    bounds = bounds.expandToInclude(strokes[i].bounds);
  }
  return bounds;
}
