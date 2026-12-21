import 'dart:math' as math;

import 'package:board17/engine/ink_engine.dart';
import 'package:board17/models/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

Stroke _makeStroke({
  String id = 's1',
  PenTool tool = PenTool.pen,
  double size = 4.0,
  double opacity = 1.0,
  required List<StrokePoint> points,
}) {
  return Stroke(
    id: id,
    tool: tool,
    colorValue: 0xFF1C1C1E,
    size: size,
    opacity: opacity,
    points: points,
    createdAtMs: 1000,
  );
}

void main() {
  group('InkEngine', () {
    test('handles single point tap and produces finite non-empty bounds', () {
      final stroke = _makeStroke(
        points: const [StrokePoint(x: 100, y: 120, pressure: 0.6, timestampMs: 10)],
      );
      final outline = InkEngine.buildOutlineData(stroke);
      expect(outline.bounds.isEmpty, isFalse);
      expect(outline.bounds.left.isFinite, isTrue);
      expect(outline.outlinePoints.length, greaterThanOrEqualTo(8));
      expect(outline.toSvgPathData(), contains('M '));
    });

    test('handles duplicate points without NaN', () {
      final stroke = _makeStroke(
        points: const [
          StrokePoint(x: 50, y: 50, pressure: 0.5, timestampMs: 10),
          StrokePoint(x: 50, y: 50, pressure: 0.5, timestampMs: 20),
          StrokePoint(x: 50, y: 50, pressure: 0.5, timestampMs: 30),
        ],
      );
      final outline = InkEngine.buildOutlineData(stroke);
      expect(outline.bounds.left.isFinite, isTrue);
      expect(outline.bounds.right.isFinite, isTrue);
      for (final p in outline.outlinePoints) {
        expect(p.dx.isFinite, isTrue);
        expect(p.dy.isFinite, isTrue);
      }
    });

    test('generates valid outlines for all 4 pen tools', () {
      final pts = List.generate(
        20,
        (i) => StrokePoint(
          x: i * 8.0,
          y: math.sin(i * 0.4) * 18.0,
          pressure: 0.2 + (i / 20.0) * 0.75,
          tilt: 0.6,
          timestampMs: i * 16,
        ),
      );
      for (final tool in PenTool.values) {
        final s = _makeStroke(id: 'tool_${tool.name}', tool: tool, points: pts);
        final data = InkEngine.buildOutlineData(s);
        expect(data.outlinePoints.length, greaterThan(10));
        expect(data.bounds.width, greaterThan(100));
        expect(data.toSvgPathData(), endsWith(' Z'));
      }
    });

    test('pencil tilt widens stroke and reduces effective opacity deterministically', () {
      final uprightPts = List.generate(
        10,
        (i) => StrokePoint(x: i * 10.0, y: 0, pressure: 0.5, tilt: 0.0, timestampMs: i * 16),
      );
      final tiltedPts = List.generate(
        10,
        (i) => StrokePoint(x: i * 10.0, y: 0, pressure: 0.5, tilt: 1.0, timestampMs: i * 16),
      );
      final upright = _makeStroke(id: 'p1', tool: PenTool.pencil, opacity: 0.8, points: uprightPts);
      final tilted = _makeStroke(id: 'p1', tool: PenTool.pencil, opacity: 0.8, points: tiltedPts);

      expect(tilted.bounds.height, greaterThan(upright.bounds.height));
      expect(
        InkEngine.effectiveOpacity(tilted),
        lessThan(InkEngine.effectiveOpacity(upright)),
      );
      // Determinism: calling twice produces identical contour.
      expect(
        InkEngine.buildOutlineData(tilted).outlinePoints,
        equals(InkEngine.buildOutlineData(tilted).outlinePoints),
      );
    });

    test('builds 1000 strokes quickly', () {
      final strokes = List.generate(
        1000,
        (idx) => _makeStroke(
          id: 'perf_$idx',
          points: List.generate(
            18,
            (i) => StrokePoint(
              x: idx * 2.0 + i * 5.0,
              y: math.cos(i * 0.5) * 10.0,
              pressure: 0.5,
              timestampMs: i * 12,
            ),
          ),
        ),
      );
      final sw = Stopwatch()..start();
      for (final s in strokes) {
        expect(s.outline.bounds.isEmpty, isFalse);
      }
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });
}
