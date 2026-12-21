import 'dart:math' as math;
import 'dart:ui' as ui;

import '../engine/ink_engine.dart';

enum PenTool {
  pen,
  marker,
  highlighter,
  pencil;

  static PenTool fromName(String? name) {
    for (final tool in PenTool.values) {
      if (tool.name == name) return tool;
    }
    return PenTool.pen;
  }
}

enum CanvasTool {
  select,
  hand,
  pen,
  marker,
  highlighter,
  pencil,
  eraser,
  lasso,
  stickyNote,
  text,
  shape,
  connector,
}

enum EraserMode { object, precision }

enum PaperStyle {
  dotGrid,
  grid,
  ruled,
  blank;

  static PaperStyle fromName(String? name) {
    for (final style in PaperStyle.values) {
      if (style.name == name) return style;
    }
    return PaperStyle.dotGrid;
  }
}

double _round2(double v) {
  if (!v.isFinite) return 0;
  return (v * 100).roundToDouble() / 100;
}

double _round3(double v) {
  if (!v.isFinite) return 0;
  return (v * 1000).roundToDouble() / 1000;
}

class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.tilt = 0.0,
    this.timestampMs = 0,
  });

  final double x;
  final double y;
  final double pressure;
  final double tilt;
  final int timestampMs;

  ui.Offset get offset => ui.Offset(x, y);

  StrokePoint transformed({
    required ui.Offset delta,
    required double scale,
    required ui.Offset pivot,
  }) {
    return StrokePoint(
      x: pivot.dx + (x - pivot.dx) * scale + delta.dx,
      y: pivot.dy + (y - pivot.dy) * scale + delta.dy,
      pressure: pressure,
      tilt: tilt,
      timestampMs: timestampMs,
    );
  }

  /// Compact positional array serialization: [x, y, pressure, tilt, timestampMs].
  List<num> toJson() => [
        _round2(x),
        _round2(y),
        _round3(pressure.clamp(0.0, 1.0)),
        _round3(tilt.clamp(0.0, 2.0)),
        timestampMs,
      ];

  factory StrokePoint.fromJson(dynamic json) {
    if (json is List && json.length >= 2) {
      final x = (json[0] as num).toDouble();
      final y = (json[1] as num).toDouble();
      final pressure = json.length >= 3 ? (json[2] as num).toDouble() : 0.5;
      final tilt = json.length >= 4 ? (json[3] as num).toDouble() : 0.0;
      final timestampMs = json.length >= 5 ? (json[4] as num).toInt() : 0;
      return StrokePoint(
        x: x.isFinite ? x : 0,
        y: y.isFinite ? y : 0,
        pressure: pressure.isFinite ? pressure.clamp(0.0, 1.0) : 0.5,
        tilt: tilt.isFinite ? tilt.clamp(0.0, 2.0) : 0.0,
        timestampMs: timestampMs,
      );
    }
    if (json is Map<String, dynamic>) {
      final x = (json['x'] as num?)?.toDouble() ?? 0;
      final y = (json['y'] as num?)?.toDouble() ?? 0;
      final pressure = (json['p'] as num?)?.toDouble() ?? 0.5;
      final tilt = (json['tilt'] as num?)?.toDouble() ?? 0.0;
      final timestampMs = (json['t'] as num?)?.toInt() ?? 0;
      return StrokePoint(
        x: x.isFinite ? x : 0,
        y: y.isFinite ? y : 0,
        pressure: pressure.isFinite ? pressure.clamp(0.0, 1.0) : 0.5,
        tilt: tilt.isFinite ? tilt.clamp(0.0, 2.0) : 0.0,
        timestampMs: timestampMs,
      );
    }
    return const StrokePoint(x: 0, y: 0);
  }
}

class Stroke {
  Stroke({
    required this.id,
    required this.tool,
    required this.colorValue,
    required this.size,
    required this.opacity,
    required List<StrokePoint> points,
    required this.createdAtMs,
    this.zIndex = 0,
    int? updatedAtMs,
  })  : points = List<StrokePoint>.unmodifiable(points),
        updatedAtMs = updatedAtMs ?? createdAtMs;

  final String id;
  final PenTool tool;
  final int colorValue;
  final double size;
  final double opacity;
  final List<StrokePoint> points;
  final int createdAtMs;
  final int zIndex;
  final int updatedAtMs;

  InkOutlineData? _cachedOutline;

  InkOutlineData get outline =>
      _cachedOutline ??= InkEngine.buildOutlineData(this);

  ui.Rect get bounds => outline.bounds;

  ui.Path get outlinePath => outline.path;

  Stroke transformed({
    ui.Offset delta = ui.Offset.zero,
    double scale = 1.0,
    ui.Offset pivot = ui.Offset.zero,
  }) {
    final safeScale = scale.isFinite ? scale.clamp(0.1, 20.0) : 1.0;
    final nextPoints = points
        .map((p) => p.transformed(delta: delta, scale: safeScale, pivot: pivot))
        .toList(growable: false);
    return Stroke(
      id: id,
      tool: tool,
      colorValue: colorValue,
      size: (size * safeScale).clamp(0.5, 160.0),
      opacity: opacity,
      points: nextPoints,
      createdAtMs: createdAtMs,
      zIndex: zIndex,
      updatedAtMs: updatedAtMs,
    );
  }

  Stroke rotated({
    required double angleRad,
    required ui.Offset pivot,
  }) {
    if (angleRad.abs() < 1e-6) return this;
    final c = math.cos(angleRad);
    final s = math.sin(angleRad);
    final nextPoints = points.map((p) {
      final dx = p.x - pivot.dx;
      final dy = p.y - pivot.dy;
      return StrokePoint(
        x: pivot.dx + dx * c - dy * s,
        y: pivot.dy + dx * s + dy * c,
        pressure: p.pressure,
        tilt: p.tilt,
        timestampMs: p.timestampMs,
      );
    }).toList(growable: false);
    return copyWith(points: nextPoints);
  }

  Stroke copyWith({
    String? id,
    PenTool? tool,
    int? colorValue,
    double? size,
    double? opacity,
    List<StrokePoint>? points,
    int? createdAtMs,
    int? zIndex,
    int? updatedAtMs,
  }) {
    return Stroke(
      id: id ?? this.id,
      tool: tool ?? this.tool,
      colorValue: colorValue ?? this.colorValue,
      size: size ?? this.size,
      opacity: opacity ?? this.opacity,
      points: points ?? this.points,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      zIndex: zIndex ?? this.zIndex,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool.name,
        'color': colorValue,
        'size': _round2(size),
        'opacity': _round3(opacity.clamp(0.0, 1.0)),
        'createdAt': createdAtMs,
        if (zIndex != 0) 'z': zIndex,
        if (updatedAtMs != createdAtMs) 'updatedAt': updatedAtMs,
        'pts': points.map((p) => p.toJson()).toList(growable: false),
      };

  factory Stroke.fromJson(Map<String, dynamic> json) {
    final rawPts = json['pts'];
    final pts = rawPts is List
        ? rawPts.map(StrokePoint.fromJson).toList(growable: false)
        : const <StrokePoint>[];
    final size = (json['size'] as num?)?.toDouble() ?? 3.2;
    final opacity = (json['opacity'] as num?)?.toDouble() ?? 1.0;
    final created = (json['createdAt'] as num?)?.toInt() ?? 0;
    return Stroke(
      id: (json['id'] as String?) ?? '',
      tool: PenTool.fromName(json['tool'] as String?),
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF1C1C1E,
      size: size.isFinite ? size.clamp(0.5, 160.0) : 3.2,
      opacity: opacity.isFinite ? opacity.clamp(0.0, 1.0) : 1.0,
      createdAtMs: created,
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? created,
      points: pts,
    );
  }
}
