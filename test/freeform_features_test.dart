import 'dart:math' as math;
import 'dart:ui';

import 'package:board17/engine/alignment_guides.dart';
import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/shape_recognizer.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

BoardController _makeController() {
  final doc = BoardDocument(
    id: 'ff-test',
    title: 'Freeform',
    paperStyle: PaperStyle.dotGrid,
    darkCanvas: false,
    viewport: const BoardViewportData(),
    strokes: <Stroke>[],
    createdAtMs: 1,
    updatedAtMs: 1,
  );
  final vp = ViewportController();
  return BoardController(document: doc, viewport: vp);
}

void main() {
  group('ShapeRecognizer (Hold-to-Shape)', () {
    test('recognizes straight line, arrow, circle, rectangle, and triangle', () {
      final linePts = List.generate(
        15,
        (i) => StrokePoint(x: i * 12.0, y: math.sin(i * 0.5) * 1.2),
      );
      final line = ShapeRecognizer.recognize(linePts, scale: 1.0);
      expect(line, isNotNull);
      expect(line!.kind, equals(RecognizedKind.line));

      final arrowPts = <StrokePoint>[
        for (var i = 0; i <= 14; i++) StrokePoint(x: i * 10.0, y: 0),
        const StrokePoint(x: 126, y: 12),
        const StrokePoint(x: 112, y: 24),
      ];
      final arrow = ShapeRecognizer.recognize(arrowPts, scale: 1.0);
      expect(arrow, isNotNull);
      expect(arrow!.kind, equals(RecognizedKind.arrow));

      final circlePts = List.generate(36, (i) {
        final a = (i / 35.0) * math.pi * 2.0;
        return StrokePoint(x: 100 + math.cos(a) * 60, y: 100 + math.sin(a) * 50);
      });
      final circle = ShapeRecognizer.recognize(circlePts, scale: 1.0);
      expect(circle, isNotNull);
      expect(circle!.kind, equals(RecognizedKind.ellipse));

      final rectPts = <StrokePoint>[
        for (var i = 0; i <= 8; i++) StrokePoint(x: i * 20.0, y: 0),
        for (var i = 1; i <= 6; i++) StrokePoint(x: 160, y: i * 20.0),
        for (var i = 1; i <= 8; i++) StrokePoint(x: 160 - i * 20.0, y: 120),
        for (var i = 1; i <= 6; i++) StrokePoint(x: 0, y: 120 - i * 20.0),
      ];
      final rect = ShapeRecognizer.recognize(rectPts, scale: 1.0);
      expect(rect, isNotNull);
      expect(rect!.kind, equals(RecognizedKind.rectangle));

      final triPts = <StrokePoint>[
        for (var i = 0; i <= 6; i++) StrokePoint(x: 60 + i * 10.0, y: i * 20.0),
        for (var i = 1; i <= 12; i++) StrokePoint(x: 120 - i * 10.0, y: 120),
        for (var i = 1; i <= 6; i++) StrokePoint(x: i * 10.0, y: 120 - i * 20.0),
      ];
      final tri = ShapeRecognizer.recognize(triPts, scale: 1.0);
      expect(tri, isNotNull);
      expect(tri!.kind, equals(RecognizedKind.triangle));
    });

    test('rejects noisy scribble curves', () {
      final scribble = List.generate(
        30,
        (i) => StrokePoint(
          x: i * 6.0 + math.sin(i * 1.4) * 28.0,
          y: math.cos(i * 0.9) * 45.0,
        ),
      );
      expect(ShapeRecognizer.recognize(scribble, scale: 1.0), isNull);
    });
  });

  group('AlignmentEngine', () {
    test('snaps edges and equal spacing cleanly', () {
      final res = AlignmentEngine.computeSnap(
        movingRect: const Rect.fromLTWH(103, 50, 80, 60),
        candidateRects: const [Rect.fromLTWH(100, 200, 80, 60)],
        threshold: 6.0,
      );
      expect(res.snappedDelta.dx, closeTo(-3.0, 0.01));
      expect(res.guides.any((g) => g.axis == GuideAxis.vertical), isTrue);

      final spacing = AlignmentEngine.computeSnap(
        movingRect: const Rect.fromLTWH(162, 0, 50, 50),
        candidateRects: const [
          Rect.fromLTWH(0, 200, 50, 50),
          Rect.fromLTWH(80, 200, 50, 50),
        ],
        threshold: 6.0,
      );
      expect(spacing.snappedDelta.dx, closeTo(-2.0, 0.01));
      expect(spacing.guides.any((g) => g.isSpacing), isTrue);
    });
  });

  group('BoardController Freeform multi-object features', () {
    test('connectors track moved shapes and undo atomically in one step', () {
      final c = _makeController();
      addTearDown(c.dispose);
      final a = c.addShape(ShapeKind.roundedRect, const Offset(100, 100));
      final b = c.addShape(ShapeKind.roundedRect, const Offset(400, 100));
      final conn = c.addConnector(
        start: a.anchorPoint(AnchorSide.right),
        end: b.anchorPoint(AnchorSide.left),
        startItemId: a.id,
        startAnchor: AnchorSide.right,
        endItemId: b.id,
        endAnchor: AnchorSide.left,
      );
      final origStartX = conn.startX;

      c.selectItemAt(a.center);
      c.beginSelectionTransform();
      c.updateSelectionTransform(delta: const Offset(50, 25));
      c.endSelectionTransform();

      final movedConn = c.itemById(conn.id) as ConnectorItem;
      expect(movedConn.startX, closeTo(origStartX + 50, 0.01));
      expect(movedConn.endX, closeTo(b.anchorPoint(AnchorSide.left).dx, 0.01));

      expect(c.undo(), isTrue);
      final revertedConn = c.itemById(conn.id) as ConnectorItem;
      expect(revertedConn.startX, closeTo(origStartX, 0.01));
    });

    test('supports group/ungroup, lock protection, z-order, align, nudge, and clipboard', () {
      final c = _makeController();
      addTearDown(c.dispose);
      final n1 = c.addStickyNote(const Offset(100, 100), startEditing: false);
      final n2 = c.addStickyNote(const Offset(260, 180), startEditing: false);

      c.selectAll();
      expect(c.selectedItemIds.length, equals(2));

      c.alignSelection('top');
      expect((c.itemById(n2.id)!).y, closeTo(c.itemById(n1.id)!.y, 0.01));

      c.groupSelection();
      expect(c.itemById(n1.id)!.groupId, isNotNull);
      expect(c.itemById(n1.id)!.groupId, equals(c.itemById(n2.id)!.groupId));

      c.clearSelection();
      c.selectItemAt(c.itemById(n1.id)!.center);
      expect(c.selectedItemIds.length, equals(2));

      c.toggleLockSelection();
      final beforeX = c.itemById(n1.id)!.x;
      c.nudgeSelection(const Offset(30, 0));
      expect(c.itemById(n1.id)!.x, closeTo(beforeX, 0.01));

      c.toggleLockSelection();
      c.nudgeSelection(const Offset(30, 0));
      expect(c.itemById(n1.id)!.x, closeTo(beforeX + 30, 0.01));

      c.ungroupSelection();
      expect(c.itemById(n1.id)!.groupId, isNull);

      c.bringSelectionToFront();
      c.sendSelectionToBack();
      c.copySelection();
      expect(c.pasteInternal(), isTrue);
      expect(c.document.items.length, equals(4));
    });
  });
}
