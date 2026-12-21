import 'dart:math' as math;
import 'dart:ui';

import 'package:board17/engine/ink_engine.dart';
import 'package:board17/engine/spatial_index.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SpatialHashIndex & Performance Benchmarks', () {
    test('indexes, updates, removes, and handles oversized entries correctly', () {
      final index = SpatialHashIndex(cellSize: 128.0);
      index.upsert('small-a', const Rect.fromLTWH(10, 10, 40, 40));
      index.upsert('small-b', const Rect.fromLTWH(1000, 1000, 40, 40));
      index.upsert('huge', const Rect.fromLTWH(0, 0, 4000, 4000));

      final hitA = index.queryRect(const Rect.fromLTWH(0, 0, 100, 100));
      expect(hitA, containsAll(['small-a', 'huge']));
      expect(hitA, isNot(contains('small-b')));

      index.upsert('small-a', const Rect.fromLTWH(1010, 1010, 40, 40));
      final hitOld = index.queryRect(const Rect.fromLTWH(0, 0, 100, 100));
      expect(hitOld, isNot(contains('small-a')));
      final hitNew = index.queryPoint(const Offset(1020, 1020), 10);
      expect(hitNew, containsAll(['small-a', 'small-b', 'huge']));

      index.remove('huge');
      expect(index.queryPoint(const Offset(50, 50), 5), isEmpty);
    });

    test('perf: IncrementalInkSession handles 1000 samples under 150ms', () {
      final sw = Stopwatch()..start();
      final session = IncrementalInkSession(
        id: 'inc-perf',
        tool: PenTool.pen,
        colorValue: 0xFF1C1C1E,
        size: 3.5,
        opacity: 1.0,
        createdAtMs: 0,
        firstPoint: const StrokePoint(x: 0, y: 0, pressure: 0.5, timestampMs: 0),
      );
      for (var i = 1; i <= 1000; i++) {
        session.addPoint(
          StrokePoint(
            x: i * 1.6,
            y: math.sin(i * 0.08) * 32.0,
            pressure: 0.3 + 0.5 * math.sin(i * 0.04).abs(),
            timestampMs: i * 8,
          ),
        );
      }
      final finalStroke = session.toStroke();
      sw.stop();

      expect(finalStroke.points.length, equals(1001));
      expect(session.livePath.getBounds().width, greaterThan(1000));
      expect(sw.elapsedMilliseconds, lessThan(150));
      // ignore: avoid_print
      print('[PERF] IncrementalInkSession 1000 pts: ${sw.elapsedMilliseconds} ms');
    });

    test('perf: 5000 strokes + 300 mixed items 100 viewport queries under 50ms', () {
      final strokeIdx = SpatialHashIndex(cellSize: 256.0);
      final itemIdx = SpatialHashIndex(cellSize: 256.0);
      final rng = math.Random(42);

      for (var i = 0; i < 5000; i++) {
        final x = rng.nextDouble() * 10000.0;
        final y = rng.nextDouble() * 10000.0;
        strokeIdx.upsert('s_$i', Rect.fromLTWH(x, y, 60.0, 28.0));
      }
      for (var i = 0; i < 300; i++) {
        final x = rng.nextDouble() * 10000.0;
        final y = rng.nextDouble() * 10000.0;
        final item = StickyNoteItem(
          id: 'i_$i',
          x: x,
          y: y,
          createdAtMs: i,
          updatedAtMs: i,
        );
        itemIdx.upsert(item.id, item.bounds);
      }

      final sw = Stopwatch()..start();
      var totalHits = 0;
      for (var q = 0; q < 100; q++) {
        final rx = (q * 73.0) % 8500.0;
        final ry = (q * 97.0) % 8500.0;
        final rect = Rect.fromLTWH(rx, ry, 1024.0, 768.0);
        totalHits += strokeIdx.queryRect(rect).length;
        totalHits += itemIdx.queryRect(rect).length;
      }
      sw.stop();

      expect(totalHits, greaterThan(0));
      expect(sw.elapsedMilliseconds, lessThan(50));
      // ignore: avoid_print
      print('[PERF] 100 viewport queries (5000 strokes + 300 items): ${sw.elapsedMilliseconds} ms (hits=$totalHits)');
    });
  });
}
