import 'dart:math' as math;
import 'dart:ui' as ui;

class RulerState {
  const RulerState({
    this.visible = false,
    this.center = ui.Offset.zero,
    this.angleRad = 0.0,
    this.length = 420.0,
    this.thickness = 46.0,
  });

  final bool visible;
  final ui.Offset center;
  final double angleRad;
  final double length;
  final double thickness;

  ui.Offset get direction => ui.Offset(math.cos(angleRad), math.sin(angleRad));
  ui.Offset get normal => ui.Offset(-math.sin(angleRad), math.cos(angleRad));

  ui.Offset get startEndpoint => center - direction * (length * 0.5);
  ui.Offset get endEndpoint => center + direction * (length * 0.5);

  /// Snaps angles close to multiples of 45° for crisp architectural lines.
  static double snapAngle(double rad, {double thresholdDeg = 4.0}) {
    const step = math.pi / 4.0;
    final snapped = (rad / step).round() * step;
    final threshold = thresholdDeg * math.pi / 180.0;
    return (rad - snapped).abs() <= threshold ? snapped : rad;
  }

  double get angleDegrees {
    var deg = angleRad * 180.0 / math.pi;
    while (deg <= -180.0) {
      deg += 360.0;
    }
    while (deg > 180.0) {
      deg -= 360.0;
    }
    return deg;
  }

  /// Transforms [worldPoint] into ruler local space `(along, across)`.
  ui.Offset toLocal(ui.Offset worldPoint) {
    final d = worldPoint - center;
    final dir = direction;
    final n = normal;
    return ui.Offset(
      d.dx * dir.dx + d.dy * dir.dy,
      d.dx * n.dx + d.dy * n.dy,
    );
  }

  bool hitTestBody(ui.Offset worldPoint, {double extra = 4.0}) {
    if (!visible) return false;
    final local = toLocal(worldPoint);
    return local.dx.abs() <= length * 0.5 + extra &&
        local.dy.abs() <= thickness * 0.5 + extra;
  }

  bool hitTestHandle(ui.Offset worldPoint, double radius) {
    if (!visible) return false;
    final local = toLocal(worldPoint);
    final nearEnd = (local.dx.abs() - length * 0.5).abs() <= radius + 12.0;
    return nearEnd && local.dy.abs() <= thickness * 0.5 + radius;
  }

  /// If [worldPoint] falls near either edge of the ruler, projects it directly
  /// onto that edge so strokes stay razor-straight.
  ui.Offset? projectPointToEdge(
    ui.Offset worldPoint, {
    required double snapThreshold,
  }) {
    if (!visible) return null;
    final local = toLocal(worldPoint);
    final halfLen = length * 0.5 + 24.0;
    if (local.dx.abs() > halfLen) return null;
    final halfThick = thickness * 0.5;
    final topDist = (local.dy + halfThick).abs();
    final bottomDist = (local.dy - halfThick).abs();
    if (topDist > snapThreshold && bottomDist > snapThreshold) return null;
    final targetAcross = topDist <= bottomDist ? -halfThick : halfThick;
    return center + direction * local.dx + normal * targetAcross;
  }

  RulerState copyWith({
    bool? visible,
    ui.Offset? center,
    double? angleRad,
    double? length,
    double? thickness,
  }) {
    return RulerState(
      visible: visible ?? this.visible,
      center: center ?? this.center,
      angleRad: angleRad ?? this.angleRad,
      length: length ?? this.length,
      thickness: thickness ?? this.thickness,
    );
  }
}
