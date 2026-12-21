import 'dart:convert';
import 'dart:io';

import 'package:board17/models/board.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/storage/board_exporter.dart';
import 'package:board17/storage/board_repository.dart';
import 'package:flutter_test/flutter_test.dart';

BoardDocument _sampleDoc() {
  return BoardDocument(
    id: 'doc-1',
    title: '架构草图',
    paperStyle: PaperStyle.grid,
    darkCanvas: false,
    viewport: const BoardViewportData(panX: 12.5, panY: -24.0, scale: 1.5),
    createdAtMs: 100,
    updatedAtMs: 200,
    strokes: [
      Stroke(
        id: 'stroke-1',
        tool: PenTool.pen,
        colorValue: 0xFF0A84FF,
        size: 3.5,
        opacity: 1.0,
        createdAtMs: 110,
        points: const [
          StrokePoint(x: 10, y: 20, pressure: 0.3, tilt: 0.1, timestampMs: 100),
          StrokePoint(x: 80, y: 60, pressure: 0.8, tilt: 0.4, timestampMs: 130),
          StrokePoint(x: 140, y: 30, pressure: 0.5, tilt: 0.2, timestampMs: 160),
        ],
      ),
    ],
  );
}

void main() {
  group('BoardRepository & BoardExporter', () {
    test('saves, reloads, duplicates, and deletes boards atomically', () async {
      final tmp = await Directory.systemTemp.createTemp('board17_test_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final repo = BoardRepository(overrideDir: tmp);
      final doc = _sampleDoc();
      await repo.saveBoard(doc);
      await repo.setLastOpenedBoardId(doc.id);

      final reloaded = await repo.loadBoard(doc.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.title, equals('架构草图'));
      expect(reloaded.paperStyle, equals(PaperStyle.grid));
      expect(reloaded.viewport.scale, closeTo(1.5, 0.001));
      expect(reloaded.strokes.single.points.length, equals(3));
      expect(reloaded.strokes.single.points[1].pressure, closeTo(0.8, 0.01));
      expect(reloaded.strokes.single.points[1].tilt, closeTo(0.4, 0.01));

      final dup = await repo.duplicateBoard(doc.id);
      expect(dup.id, isNot(equals(doc.id)));
      expect((await repo.listBoards()).length, equals(2));

      await repo.deleteBoard(dup.id);
      expect((await repo.listBoards()).length, equals(1));
    });

    test('exports valid SVG, PDF, and round-trip .17board JSON', () async {
      final doc = _sampleDoc();

      final svg = BoardExporter.exportSvgString(doc);
      expect(svg, contains('<svg'));
      expect(svg, contains('<path d="M '));
      expect(svg, contains('#0a84ff'));

      final pdfBytes = await BoardExporter.exportPdfBytes(doc);
      expect(pdfBytes.length, greaterThan(200));
      final header = ascii.decode(pdfBytes.sublist(0, 5));
      expect(header, equals('%PDF-'));

      final jsonStr = BoardExporter.exportBoardJsonString(doc);
      final restored = BoardExporter.importBoardDocumentFromJson(jsonStr);
      expect(restored.title, equals(doc.title));
      expect(restored.strokes.single.points.length, equals(3));
      expect(restored.strokes.single.colorValue, equals(0xFF0A84FF));

      final pngBytes = await BoardExporter.renderPngBytes(doc);
      expect(pngBytes.length, greaterThan(200));
      expect(
        pngBytes.sublist(0, 4),
        equals([0x89, 0x50, 0x4E, 0x47]),
      );
    });
  });
}
