import 'package:board17/engine/hit_test.dart';
import 'package:board17/models/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

Stroke _lineStroke({
  String id = 'line',
  double y = 0,
  double fromX = 0,
  double toX = 100,
  int steps = 10,
}) {
  final pts = List.generate(
    steps + 1,
    (i) => StrokePoint(
      x: fromX + (toX - fromX) * (i / steps),
      y: y,
      pressure: 0.5,
      timestampMs: i * 16,
    ),
  );
  return Stroke(
    id: id,
    tool: PenTool.pen,
    colorValue: 0xFF000000,
    size: 4.0,
    opacity: 1.0,
    points: pts,
    createdAtMs: 1,
  );
}

void main() {
  group('Hit testing and precision eraser', () {
    test('hitTestStroke detects near and rejects far points', () {
      final s = _lineStroke(fromX: 0, toX: 100, y: 20);
      expect(hitTestStroke(s, const Offset(50, 22), 8), isTrue);
      expect(hitTestStroke(s, const Offset(50, 60), 8), isFalse);
    });

    test('splitStrokeByEraser splits middle of a stroke into 2 sub-strokes', () {
      var seq = 0;
      final s = _lineStroke(fromX: 0, toX: 100, y: 0, steps: 20);
      final result = splitStrokeByEraser(
        s,
        const Offset(50, 0),
        10.0,
        () => 'piece_${seq++}',
      );
      expect(result, isNotNull);
      expect(result!.length, equals(2));
      expect(result[0].bounds.right, lessThan(50));
      expect(result[1].bounds.left, greaterThan(50));
    });

    test('splitStrokeByEraser removes long segment passing through eraser circle', () {
      var seq = 0;
      final s = _lineStroke(fromX: 0, toX: 200, y: 0, steps: 1);
      final result = splitStrokeByEraser(
        s,
        const Offset(100, 0),
        15.0,
        () => 'seg_${seq++}',
      );
      expect(result, isNotNull);
      expect(result!.length, equals(2));
    });

    test('splitStrokeByEraser returns empty list when erasing whole short stroke', () {
      var seq = 0;
      final s = _lineStroke(fromX: 48, toX: 52, y: 0, steps: 2);
      final result = splitStrokeByEraser(
        s,
        const Offset(50, 0),
        20.0,
        () => 'x_${seq++}',
      );
      expect(result, isNotNull);
      expect(result!, isEmpty);
    });

    test('selectStrokesByLasso selects enclosed strokes and excludes outside strokes', () {
      final inside = _lineStroke(id: 'in', fromX: 20, toX: 60, y: 40);
      final outside = _lineStroke(id: 'out', fromX: 200, toX: 260, y: 200);
      const lasso = [
        Offset(0, 0),
        Offset(100, 0),
        Offset(100, 100),
        Offset(0, 100),
      ];
      final selected = selectStrokesByLasso([inside, outside], lasso);
      expect(selected, equals({'in'}));
    });
  });
}
