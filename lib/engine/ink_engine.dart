import 'dart:math' as math;
import 'dart:ui' as ui;

import '../models/stroke.dart';

class _ToolProfile {
  const _ToolProfile({
    required this.streamline,
    required this.minPressureFactor,
    required this.maxPressureFactor,
    required this.minSpeedFactor,
    required this.maxSpeedFactor,
    required this.taperStartFrac,
    required this.taperStartMin,
    required this.taperEndFrac,
    required this.taperEndMin,
    required this.grainAmount,
    required this.constantWidth,
    required this.flatCap,
  });

  final double streamline;
  final double minPressureFactor;
  final double maxPressureFactor;
  final double minSpeedFactor;
  final double maxSpeedFactor;
  final double taperStartFrac;
  final double taperStartMin;
  final double taperEndFrac;
  final double taperEndMin;
  final double grainAmount;
  final bool constantWidth;
  final bool flatCap;
}

const _penProfile = _ToolProfile(
  streamline: 0.42,
  minPressureFactor: 0.36,
  maxPressureFactor: 1.38,
  minSpeedFactor: 0.52,
  maxSpeedFactor: 1.22,
  taperStartFrac: 0.12,
  taperStartMin: 0.30,
  taperEndFrac: 0.16,
  taperEndMin: 0.18,
  grainAmount: 0.0,
  constantWidth: false,
  flatCap: false,
);

const _markerProfile = _ToolProfile(
  streamline: 0.48,
  minPressureFactor: 0.78,
  maxPressureFactor: 1.18,
  minSpeedFactor: 0.84,
  maxSpeedFactor: 1.08,
  taperStartFrac: 0.05,
  taperStartMin: 0.76,
  taperEndFrac: 0.07,
  taperEndMin: 0.70,
  grainAmount: 0.0,
  constantWidth: false,
  flatCap: false,
);

const _highlighterProfile = _ToolProfile(
  streamline: 0.55,
  minPressureFactor: 0.96,
  maxPressureFactor: 1.04,
  minSpeedFactor: 1.0,
  maxSpeedFactor: 1.0,
  taperStartFrac: 0.0,
  taperStartMin: 1.0,
  taperEndFrac: 0.0,
  taperEndMin: 1.0,
  grainAmount: 0.0,
  constantWidth: true,
  flatCap: true,
);

const _pencilProfile = _ToolProfile(
  streamline: 0.28,
  minPressureFactor: 0.44,
  maxPressureFactor: 1.36,
  minSpeedFactor: 0.60,
  maxSpeedFactor: 1.14,
  taperStartFrac: 0.10,
  taperStartMin: 0.45,
  taperEndFrac: 0.14,
  taperEndMin: 0.30,
  grainAmount: 0.09,
  constantWidth: false,
  flatCap: false,
);

_ToolProfile _profileFor(PenTool tool) {
  switch (tool) {
    case PenTool.pen:
      return _penProfile;
    case PenTool.marker:
      return _markerProfile;
    case PenTool.highlighter:
      return _highlighterProfile;
    case PenTool.pencil:
      return _pencilProfile;
  }
}

class InkOutlineData {
  const InkOutlineData({
    required this.path,
    required this.outlinePoints,
    required this.bounds,
    required this.averageTilt,
  });

  final ui.Path path;

  /// Ordered closed polygon vertices (used by SVG/PDF midpoint Bézier export).
  final List<ui.Offset> outlinePoints;

  final ui.Rect bounds;
  final double averageTilt;

  /// Builds SVG path data string matching [path] via midpoint quadratic Béziers.
  String toSvgPathData() {
    if (outlinePoints.isEmpty) return '';
    if (outlinePoints.length < 3) {
      final p = outlinePoints.first;
      return 'M ${_f(p.dx)} ${_f(p.dy)} Z';
    }
    final buf = StringBuffer();
    final first = outlinePoints.first;
    final last = outlinePoints.last;
    final startMidX = (last.dx + first.dx) * 0.5;
    final startMidY = (last.dy + first.dy) * 0.5;
    buf.write('M ${_f(startMidX)} ${_f(startMidY)}');
    final n = outlinePoints.length;
    for (var i = 0; i < n; i++) {
      final curr = outlinePoints[i];
      final next = outlinePoints[(i + 1) % n];
      final midX = (curr.dx + next.dx) * 0.5;
      final midY = (curr.dy + next.dy) * 0.5;
      buf.write(' Q ${_f(curr.dx)} ${_f(curr.dy)} ${_f(midX)} ${_f(midY)}');
    }
    buf.write(' Z');
    return buf.toString();
  }

  static String _f(double v) => v.toStringAsFixed(2);
}

class InkEngine {
  const InkEngine._();

  static const double _eps = 1e-6;
  static const double _minPointSpacing = 0.15;

  /// Builds cached geometry (path, export contour points, bounding box).
  static InkOutlineData buildOutlineData(Stroke stroke) {
    final raw = stroke.points;
    if (raw.isEmpty) {
      return InkOutlineData(
        path: ui.Path(),
        outlinePoints: const [],
        bounds: ui.Rect.zero,
        averageTilt: 0.0,
      );
    }

    final profile = _profileFor(stroke.tool);
    final baseRadius = math.max(0.25, stroke.size * 0.5);
    final avgTilt = _computeAverageTilt(raw);

    // Filter out coincident/jitter points while preserving final point.
    final filtered = <StrokePoint>[raw.first];
    for (var i = 1; i < raw.length; i++) {
      final prev = filtered.last;
      final curr = raw[i];
      final dx = curr.x - prev.x;
      final dy = curr.y - prev.y;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist >= _minPointSpacing || i == raw.length - 1) {
        if (dist < _eps && i == raw.length - 1 && filtered.length > 1) {
          continue;
        }
        if (dist >= _minPointSpacing) {
          filtered.add(curr);
        }
      }
    }

    // Single dot or ultra-short tap.
    if (filtered.length == 1) {
      return _buildDot(filtered.first.offset, baseRadius, avgTilt);
    }

    // Compute smoothed positions via EMA streamline while anchoring endpoints.
    final positions = List<ui.Offset>.filled(filtered.length, ui.Offset.zero);
    positions[0] = filtered[0].offset;
    final alpha = 1.0 - profile.streamline;
    for (var i = 1; i < filtered.length - 1; i++) {
      final prev = positions[i - 1];
      final curr = filtered[i].offset;
      positions[i] = ui.Offset(
        prev.dx + (curr.dx - prev.dx) * alpha,
        prev.dy + (curr.dy - prev.dy) * alpha,
      );
    }
    positions[filtered.length - 1] = filtered.last.offset;

    // Cumulative arc lengths.
    final arcLen = List<double>.filled(filtered.length, 0.0);
    for (var i = 1; i < filtered.length; i++) {
      final dx = positions[i].dx - positions[i - 1].dx;
      final dy = positions[i].dy - positions[i - 1].dy;
      arcLen[i] = arcLen[i - 1] + math.sqrt(dx * dx + dy * dy);
    }
    final totalLen = arcLen.last;
    if (totalLen < 0.5) {
      return _buildDot(positions.first, baseRadius, avgTilt);
    }

    // Detect whether real stylus pressure variation is present.
    final hasRealPressure = _detectRealPressure(filtered);

    // Compute per-point radii.
    final radii = List<double>.filled(filtered.length, baseRadius);
    final seed = stroke.id.hashCode;
    var smoothedFactor = 1.0;

    for (var i = 0; i < filtered.length; i++) {
      double factor;
      if (profile.constantWidth) {
        factor = 1.0;
      } else if (hasRealPressure) {
        final p = filtered[i].pressure.clamp(0.02, 1.0);
        final curved = math.pow(p, 0.72).toDouble();
        factor = profile.minPressureFactor +
            (profile.maxPressureFactor - profile.minPressureFactor) * curved;
        if (i == 0) {
          smoothedFactor = factor;
        } else {
          smoothedFactor = smoothedFactor * 0.55 + factor * 0.45;
        }
        factor = smoothedFactor;
      } else {
        if (i == 0) {
          factor = 0.92;
          smoothedFactor = factor;
        } else {
          final dx = positions[i].dx - positions[i - 1].dx;
          final dy = positions[i].dy - positions[i - 1].dy;
          final dist = math.sqrt(dx * dx + dy * dy);
          final dt = math.max(1, filtered[i].timestampMs - filtered[i - 1].timestampMs);
          // Typical comfortable handwriting speed: ~0.05..1.6 world px/ms.
          final velocity = (dist / dt).clamp(0.0, 2.2);
          final normV = (velocity / 1.45).clamp(0.0, 1.0);
          final rawFactor = profile.maxSpeedFactor -
              (profile.maxSpeedFactor - profile.minSpeedFactor) * normV;
          smoothedFactor = smoothedFactor * 0.65 + rawFactor * 0.35;
          factor = smoothedFactor;
        }
      }

      // Pencil tilt shading (broad side shading when angled past 0.35 rad).
      if (stroke.tool == PenTool.pencil && filtered[i].tilt > 0.35) {
        final tiltT = ((filtered[i].tilt - 0.35) / 0.9).clamp(0.0, 1.0);
        factor *= 1.0 + tiltT * 1.15;
      }

      // Start & end tapers for natural entry/exit points.
      final s = arcLen[i];
      final startWindow = math.max(0.001, totalLen * profile.taperStartFrac);
      final endWindow = math.max(0.001, totalLen * profile.taperEndFrac);
      var taper = 1.0;
      if (profile.taperStartFrac > 0 && s < startWindow) {
        final t = _smoothstep(s / startWindow);
        taper *= profile.taperStartMin + (1.0 - profile.taperStartMin) * t;
      }
      final rem = totalLen - s;
      if (profile.taperEndFrac > 0 && rem < endWindow) {
        final t = _smoothstep(rem / endWindow);
        taper *= profile.taperEndMin + (1.0 - profile.taperEndMin) * t;
      }
      factor *= taper;

      // Deterministic graphite grain perturbation for pencil.
      if (profile.grainAmount > 0) {
        final h = _hashUnit(seed, i);
        factor *= 1.0 + h * profile.grainAmount;
      }

      radii[i] = math.max(0.2, baseRadius * factor);
    }

    // Build unit normals along the spine with zero-length guards.
    final normals = List<ui.Offset>.filled(filtered.length, const ui.Offset(0, 1));
    final tangents = List<ui.Offset>.filled(filtered.length, const ui.Offset(1, 0));
    var lastTangent = const ui.Offset(1, 0);
    for (var i = 0; i < filtered.length; i++) {
      ui.Offset d;
      if (i == 0) {
        d = positions[1] - positions[0];
      } else if (i == filtered.length - 1) {
        d = positions[i] - positions[i - 1];
      } else {
        d = positions[i + 1] - positions[i - 1];
      }
      final len = math.sqrt(d.dx * d.dx + d.dy * d.dy);
      if (len >= _eps) {
        lastTangent = ui.Offset(d.dx / len, d.dy / len);
      }
      tangents[i] = lastTangent;
      normals[i] = ui.Offset(-lastTangent.dy, lastTangent.dx);
    }

    // Left and right contour points.
    final leftPts = <ui.Offset>[];
    final rightPts = <ui.Offset>[];
    for (var i = 0; i < filtered.length; i++) {
      final p = positions[i];
      final n = normals[i];
      final r = radii[i];
      leftPts.add(ui.Offset(p.dx + n.dx * r, p.dy + n.dy * r));
      rightPts.add(ui.Offset(p.dx - n.dx * r, p.dy - n.dy * r));
    }

    // Compose closed outline polygon with rounded or flat end caps.
    final outlinePts = <ui.Offset>[];
    outlinePts.addAll(leftPts);

    if (profile.flatCap) {
      final endT = tangents.last;
      final endCapExt = radii.last * 0.25;
      outlinePts.add(leftPts.last + endT * endCapExt);
      outlinePts.add(rightPts.last + endT * endCapExt);
    } else {
      _appendArcCap(
        outlinePts,
        center: positions.last,
        startAngle: math.atan2(normals.last.dy, normals.last.dx),
        radius: radii.last,
        sweep: -math.pi,
        steps: 4,
      );
    }

    for (var i = rightPts.length - 1; i >= 0; i--) {
      outlinePts.add(rightPts[i]);
    }

    if (profile.flatCap) {
      final startT = tangents.first;
      final startCapExt = radii.first * 0.25;
      outlinePts.add(rightPts.first - startT * startCapExt);
      outlinePts.add(leftPts.first - startT * startCapExt);
    } else {
      _appendArcCap(
        outlinePts,
        center: positions.first,
        startAngle: math.atan2(-normals.first.dy, -normals.first.dx),
        radius: radii.first,
        sweep: -math.pi,
        steps: 4,
      );
    }

    // Build smooth closed path using quadratic midpoint Bézier segments.
    final path = _buildMidpointBezierPath(outlinePts);
    final bounds = _computeBounds(outlinePts);

    return InkOutlineData(
      path: path,
      outlinePoints: List<ui.Offset>.unmodifiable(outlinePts),
      bounds: bounds,
      averageTilt: avgTilt,
    );
  }

  static ui.Path buildOutlinePath(Stroke stroke) => buildOutlineData(stroke).path;

  static ui.Rect computeStrokeBounds(Stroke stroke) =>
      buildOutlineData(stroke).bounds;

  /// Effective opacity adjusting highlighter readability & pencil tilt shading.
  static double effectiveOpacity(Stroke stroke) {
    var base = stroke.opacity.clamp(0.05, 1.0);
    if (stroke.tool == PenTool.highlighter) {
      return base.clamp(0.1, 0.55);
    }
    if (stroke.tool == PenTool.pencil) {
      final avgTilt = stroke.outline.averageTilt;
      final tiltDim = avgTilt > 0.35
          ? ((avgTilt - 0.35) / 0.9).clamp(0.0, 1.0) * 0.16
          : 0.0;
      base = (base - tiltDim).clamp(0.35, 0.90);
    }
    return base;
  }

  /// Creates the configured [ui.Paint] matching light/dark canvas theme.
  static ui.Paint buildPaint(Stroke stroke, {required bool darkCanvas}) {
    final color = ui.Color(stroke.colorValue);
    final alpha = effectiveOpacity(stroke);
    final paint = ui.Paint()
      ..style = ui.PaintingStyle.fill
      ..isAntiAlias = true
      ..color = color.withValues(alpha: alpha);

    if (stroke.tool == PenTool.highlighter) {
      paint.blendMode =
          darkCanvas ? ui.BlendMode.srcOver : ui.BlendMode.multiply;
      paint.color = color.withValues(alpha: darkCanvas ? math.max(alpha, 0.38) : alpha);
    } else {
      paint.blendMode = ui.BlendMode.srcOver;
    }
    return paint;
  }

  static InkOutlineData _buildDot(
    ui.Offset center,
    double radius,
    double avgTilt,
  ) {
    final r = math.max(0.4, radius);
    const segments = 12;
    final pts = <ui.Offset>[];
    for (var i = 0; i < segments; i++) {
      final angle = (math.pi * 2 * i) / segments;
      pts.add(ui.Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r,
      ));
    }
    final path = ui.Path()
      ..addOval(ui.Rect.fromCircle(center: center, radius: r));
    final bounds = ui.Rect.fromCircle(center: center, radius: r + 1.0);
    return InkOutlineData(
      path: path,
      outlinePoints: List<ui.Offset>.unmodifiable(pts),
      bounds: bounds,
      averageTilt: avgTilt,
    );
  }

  static void _appendArcCap(
    List<ui.Offset> out, {
    required ui.Offset center,
    required double startAngle,
    required double radius,
    required double sweep,
    required int steps,
  }) {
    for (var i = 1; i < steps; i++) {
      final angle = startAngle + sweep * (i / steps);
      out.add(ui.Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      ));
    }
  }

  static ui.Path _buildMidpointBezierPath(List<ui.Offset> pts) {
    final path = ui.Path();
    if (pts.isEmpty) return path;
    if (pts.length < 3) {
      path.moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].dx, pts[i].dy);
      }
      path.close();
      return path;
    }
    final n = pts.length;
    final startMid = ui.Offset(
      (pts[n - 1].dx + pts[0].dx) * 0.5,
      (pts[n - 1].dy + pts[0].dy) * 0.5,
    );
    path.moveTo(startMid.dx, startMid.dy);
    for (var i = 0; i < n; i++) {
      final curr = pts[i];
      final next = pts[(i + 1) % n];
      final midX = (curr.dx + next.dx) * 0.5;
      final midY = (curr.dy + next.dy) * 0.5;
      path.quadraticBezierTo(curr.dx, curr.dy, midX, midY);
    }
    path.close();
    return path;
  }

  static ui.Rect _computeBounds(List<ui.Offset> pts) {
    if (pts.isEmpty) return ui.Rect.zero;
    var minX = pts.first.dx;
    var minY = pts.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }
    return ui.Rect.fromLTRB(minX - 1, minY - 1, maxX + 1, maxY + 1);
  }

  static bool _detectRealPressure(List<StrokePoint> pts) {
    var minP = double.infinity;
    var maxP = double.negativeInfinity;
    for (final p in pts) {
      final v = p.pressure;
      if (v < minP) minP = v;
      if (v > maxP) maxP = v;
    }
    return (maxP - minP) > 0.035;
  }

  static double _computeAverageTilt(List<StrokePoint> pts) {
    if (pts.isEmpty) return 0.0;
    var sum = 0.0;
    for (final p in pts) {
      sum += p.tilt;
    }
    return sum / pts.length;
  }

  static double _smoothstep(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3.0 - 2.0 * x);
  }

  /// Deterministic pseudo-random number in [-1, 1] keyed by stroke seed & index.
  static double _hashUnit(int seed, int index) {
    var h = (seed ^ (index * 0x9E3779B9)) & 0xFFFFFFFF;
    h = ((h ^ (h >> 16)) * 0x7FEB352D) & 0xFFFFFFFF;
    h = ((h ^ (h >> 15)) * 0x846CA68B) & 0xFFFFFFFF;
    h = h ^ (h >> 16);
    return ((h & 0xFFFF) / 32767.5) - 1.0;
  }
}

/// O(1)-amortized incremental 120Hz active stroke path builder.
/// Baked quads stay immutable inside [_bakedPath]; only the last [_tailWindow]
/// points are re-tessellated with end taper on each pointer sample.
class IncrementalInkSession {
  IncrementalInkSession({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.size,
    required this.opacity,
    required this.createdAtMs,
    this.zIndex = 0,
    required StrokePoint firstPoint,
  })  : _profile = _profileFor(tool),
        _seed = id.hashCode,
        _baseRadius = math.max(0.25, size * 0.5) {
    _raw.add(firstPoint);
    _positions.add(firstPoint.offset);
    _arcLen.add(0.0);
    _radii.add(_baseRadius * (_profile.constantWidth ? 1.0 : 0.92));
    _normals.add(const ui.Offset(0, 1));
    _smoothedFactor = _profile.constantWidth ? 1.0 : 0.92;
    _rebuildLivePath();
  }

  static const int _tailWindow = 10;

  final String id;
  final PenTool tool;
  final int colorValue;
  final double size;
  final double opacity;
  final int createdAtMs;
  final int zIndex;

  final _ToolProfile _profile;
  final int _seed;
  final double _baseRadius;

  final List<StrokePoint> _raw = <StrokePoint>[];
  final List<ui.Offset> _positions = <ui.Offset>[];
  final List<double> _arcLen = <double>[];
  final List<double> _radii = <double>[];
  final List<ui.Offset> _normals = <ui.Offset>[];
  final ui.Path _bakedPath = ui.Path();
  int _bakedUpTo = 0;
  double _smoothedFactor = 1.0;
  ui.Offset _lastTangent = const ui.Offset(1, 0);
  bool _hasRealPressure = false;
  double _minP = double.infinity;
  double _maxP = double.negativeInfinity;
  ui.Path _livePath = ui.Path();

  List<StrokePoint> get points => _raw;
  ui.Path get livePath => _livePath;
  int get pointCount => _raw.length;

  void addPoint(StrokePoint point) {
    final prevRaw = _raw.last;
    final dx = point.x - prevRaw.x;
    final dy = point.y - prevRaw.y;
    if ((dx * dx + dy * dy) < 0.04) return;

    _raw.add(point);
    if (point.pressure < _minP) _minP = point.pressure;
    if (point.pressure > _maxP) _maxP = point.pressure;
    if (_raw.length == 1) return;
    _hasRealPressure = (_maxP - _minP) > 0.035;

    final i = _raw.length - 1;
    final prevPos = _positions[i - 1];
    final alpha = 1.0 - _profile.streamline;
    final pos = ui.Offset(
      prevPos.dx + (point.x - prevPos.dx) * alpha,
      prevPos.dy + (point.y - prevPos.dy) * alpha,
    );
    _positions.add(pos);

    final segDx = pos.dx - prevPos.dx;
    final segDy = pos.dy - prevPos.dy;
    final segLen = math.sqrt(segDx * segDx + segDy * segDy);
    _arcLen.add(_arcLen[i - 1] + segLen);

    double factor;
    if (_profile.constantWidth) {
      factor = 1.0;
    } else if (_hasRealPressure) {
      final p = point.pressure.clamp(0.02, 1.0);
      final curved = math.pow(p, 0.72).toDouble();
      final rawF = _profile.minPressureFactor +
          (_profile.maxPressureFactor - _profile.minPressureFactor) * curved;
      _smoothedFactor = _smoothedFactor * 0.55 + rawF * 0.45;
      factor = _smoothedFactor;
    } else {
      final dt = math.max(1, point.timestampMs - prevRaw.timestampMs);
      final velocity = (segLen / dt).clamp(0.0, 2.2);
      final normV = (velocity / 1.45).clamp(0.0, 1.0);
      final rawF = _profile.maxSpeedFactor -
          (_profile.maxSpeedFactor - _profile.minSpeedFactor) * normV;
      _smoothedFactor = _smoothedFactor * 0.65 + rawF * 0.35;
      factor = _smoothedFactor;
    }

    if (tool == PenTool.pencil && point.tilt > 0.35) {
      final tiltT = ((point.tilt - 0.35) / 0.9).clamp(0.0, 1.0);
      factor *= 1.0 + tiltT * 1.15;
    }
    if (_profile.grainAmount > 0) {
      factor *= 1.0 + InkEngine._hashUnit(_seed, i) * _profile.grainAmount;
    }
    _radii.add(math.max(0.2, _baseRadius * factor));

    if (segLen >= 1e-5) {
      _lastTangent = ui.Offset(segDx / segLen, segDy / segLen);
    }
    final n = ui.Offset(-_lastTangent.dy, _lastTangent.dx);
    if (i == 1) {
      _normals[0] = n;
    }
    _normals.add(n);

    _bakeStableSegments();
    _rebuildLivePath();
  }

  void _bakeStableSegments() {
    final limit = _positions.length - _tailWindow;
    if (limit <= _bakedUpTo + 1) return;
    while (_bakedUpTo < limit - 1) {
      final i = _bakedUpTo;
      final j = i + 1;
      final p0 = _positions[i];
      final p1 = _positions[j];
      final n0 = _normals[i];
      final n1 = _normals[j];
      final r0 = _taperedRadius(i, isLive: false);
      final r1 = _taperedRadius(j, isLive: false);
      final quad = ui.Path()
        ..moveTo(p0.dx + n0.dx * r0, p0.dy + n0.dy * r0)
        ..lineTo(p1.dx + n1.dx * r1, p1.dy + n1.dy * r1)
        ..lineTo(p1.dx - n1.dx * r1, p1.dy - n1.dy * r1)
        ..lineTo(p0.dx - n0.dx * r0, p0.dy - n0.dy * r0)
        ..close();
      _bakedPath.addPath(quad, ui.Offset.zero);
      if (!_profile.flatCap) {
        _bakedPath.addOval(ui.Rect.fromCircle(center: p1, radius: r1));
      }
      _bakedUpTo = j;
    }
  }

  double _taperedRadius(int i, {required bool isLive}) {
    var r = _radii[i];
    final totalLen = math.max(1.0, _arcLen.last);
    final s = _arcLen[i];
    if (_profile.taperStartFrac > 0) {
      final startWindow = math.max(1.0, totalLen * _profile.taperStartFrac);
      if (s < startWindow) {
        final t = InkEngine._smoothstep(s / startWindow);
        r *= _profile.taperStartMin + (1.0 - _profile.taperStartMin) * t;
      }
    }
    if (isLive && _profile.taperEndFrac > 0 && _positions.length > 3) {
      final endWindow = math.max(1.0, totalLen * _profile.taperEndFrac);
      final rem = totalLen - s;
      if (rem < endWindow) {
        final t = InkEngine._smoothstep(rem / endWindow);
        r *= _profile.taperEndMin + (1.0 - _profile.taperEndMin) * t;
      }
    }
    return math.max(0.2, r);
  }

  void _rebuildLivePath() {
    if (_positions.length == 1) {
      _livePath = ui.Path()
        ..addOval(ui.Rect.fromCircle(center: _positions.first, radius: _baseRadius));
      return;
    }
    final path = ui.Path()..addPath(_bakedPath, ui.Offset.zero);
    final startIdx = math.max(0, _bakedUpTo);
    final tailLeft = <ui.Offset>[];
    final tailRight = <ui.Offset>[];
    for (var i = startIdx; i < _positions.length; i++) {
      final p = _positions[i];
      final n = _normals[i];
      final r = _taperedRadius(i, isLive: true);
      tailLeft.add(ui.Offset(p.dx + n.dx * r, p.dy + n.dy * r));
      tailRight.add(ui.Offset(p.dx - n.dx * r, p.dy - n.dy * r));
    }
    final outline = <ui.Offset>[...tailLeft];
    for (var i = tailRight.length - 1; i >= 0; i--) {
      outline.add(tailRight[i]);
    }
    if (outline.length >= 3) {
      path.addPath(InkEngine._buildMidpointBezierPath(outline), ui.Offset.zero);
    }
    if (!_profile.flatCap) {
      path.addOval(
        ui.Rect.fromCircle(
          center: _positions.last,
          radius: _taperedRadius(_positions.length - 1, isLive: true),
        ),
      );
      if (startIdx == 0) {
        path.addOval(
          ui.Rect.fromCircle(
            center: _positions.first,
            radius: _taperedRadius(0, isLive: true),
          ),
        );
      }
    }
    _livePath = path;
  }

  Stroke toStroke() {
    return Stroke(
      id: id,
      tool: tool,
      colorValue: colorValue,
      size: size,
      opacity: opacity,
      points: List<StrokePoint>.from(_raw),
      createdAtMs: createdAtMs,
      zIndex: zIndex,
    );
  }
}
