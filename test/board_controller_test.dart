import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/stroke.dart';
import 'package:flutter_test/flutter_test.dart';

BoardController _createController() {
  final doc = BoardDocument(
    id: 'test-board',
    title: 'Test',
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
  group('BoardController', () {
    test('add, undo, and redo strokes cleanly', () {
      final c = _createController();
      addTearDown(c.dispose);
      c.beginStroke(const StrokePoint(x: 10, y: 10, timestampMs: 1));
      c.appendStrokePoint(const StrokePoint(x: 60, y: 20, timestampMs: 20));
      c.commitActiveStroke();

      expect(c.document.strokes.length, equals(1));
      expect(c.canUndo, isTrue);

      expect(c.undo(), isTrue);
      expect(c.document.strokes, isEmpty);
      expect(c.canRedo, isTrue);

      expect(c.redo(), isTrue);
      expect(c.document.strokes.length, equals(1));
    });

    test('coalesces multi-step precision eraser drag into single undo', () {
      final c = _createController();
      addTearDown(c.dispose);
      c.beginStroke(const StrokePoint(x: 0, y: 0, timestampMs: 1));
      for (var i = 1; i <= 20; i++) {
        c.appendStrokePoint(StrokePoint(x: i * 5.0, y: 0, timestampMs: i * 10));
      }
      c.commitActiveStroke();
      final originalId = c.document.strokes.single.id;

      c.selectTool(CanvasTool.eraser);
      c.setEraserMode(EraserMode.precision);
      c.beginEraserDrag(const Offset(40, 0));
      c.applyEraserAt(const Offset(55, 0));
      c.endEraserDrag();

      expect(c.document.strokes.length, equals(2));
      expect(c.undo(), isTrue);
      expect(c.document.strokes.length, equals(1));
      expect(c.document.strokes.single.id, equals(originalId));
    });

    test('stylus detection auto-enables stylus-only palm rejection mode', () {
      final c = _createController();
      addTearDown(c.dispose);
      expect(c.stylusOnlyMode, isFalse);
      c.onStylusDetected();
      expect(c.stylusOnlyMode, isTrue);
      // Toggling off manually should not be overridden automatically again.
      c.toggleStylusOnlyMode();
      expect(c.stylusOnlyMode, isFalse);
      c.onStylusDetected();
      expect(c.stylusOnlyMode, isFalse);
    });

    test('lasso selection transform, recolor, duplicate, and delete work', () {
      final c = _createController();
      addTearDown(c.dispose);
      c.beginStroke(const StrokePoint(x: 20, y: 20, timestampMs: 1));
      c.appendStrokePoint(const StrokePoint(x: 50, y: 50, timestampMs: 20));
      c.commitActiveStroke();

      c.selectTool(CanvasTool.lasso);
      c.beginLasso(const Offset(0, 0));
      c.appendLassoPoint(const Offset(80, 0));
      c.appendLassoPoint(const Offset(80, 80));
      c.appendLassoPoint(const Offset(0, 80));
      c.endLasso();
      expect(c.selectedStrokeIds.length, equals(1));

      c.beginSelectionTransform();
      c.updateSelectionTransform(delta: const Offset(10, 15));
      c.endSelectionTransform();
      expect(c.document.strokes.single.points.first.x, closeTo(30, 0.1));

      c.recolorSelection(0xFFFF3B30);
      expect(c.document.strokes.single.colorValue, equals(0xFFFF3B30));

      c.duplicateSelection();
      expect(c.document.strokes.length, equals(2));

      c.deleteSelection();
      expect(c.document.strokes.length, equals(1));
    });

    test('viewport zoomAt preserves focal world coordinate', () {
      final vp = ViewportController();
      addTearDown(vp.dispose);
      const focal = Offset(300, 200);
      final before = vp.screenToWorld(focal);
      vp.zoomAt(focal, 2.5);
      final after = vp.screenToWorld(focal);
      expect(after.dx, closeTo(before.dx, 0.001));
      expect(after.dy, closeTo(before.dy, 0.001));
    });
  });
}
