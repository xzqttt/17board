import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/main.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/storage/board_repository.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryBoardRepository extends BoardRepository {
  final Map<String, BoardDocument> _store = <String, BoardDocument>{};
  String? _lastId;
  int _seq = 1;

  BoardDocument _cloneDoc(BoardDocument doc) => BoardDocument.fromJson(doc.toJson());

  @override
  Future<List<BoardMeta>> listBoards() async {
    final metas = _store.values.map((d) => d.toMeta()).toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return metas;
  }

  @override
  Future<String?> getLastOpenedBoardId() async => _lastId;

  @override
  Future<void> setLastOpenedBoardId(String id) async {
    _lastId = id;
  }

  @override
  Future<BoardDocument> loadOrCreateInitialBoard() async {
    if (_lastId != null && _store.containsKey(_lastId)) {
      return _cloneDoc(_store[_lastId]!);
    }
    if (_store.isNotEmpty) {
      final first = _store.values.first;
      _lastId = first.id;
      return _cloneDoc(first);
    }
    return createBoard(title: '未命名白板');
  }

  @override
  Future<BoardDocument> createBoard({
    String title = '未命名白板',
    PaperStyle paperStyle = PaperStyle.dotGrid,
    bool darkCanvas = false,
  }) async {
    final id = 'mem-board-${_seq++}';
    final now = DateTime.now().millisecondsSinceEpoch;
    final doc = BoardDocument(
      id: id,
      title: title,
      paperStyle: paperStyle,
      darkCanvas: darkCanvas,
      viewport: const BoardViewportData(),
      strokes: <Stroke>[],
      createdAtMs: now,
      updatedAtMs: now,
    );
    _store[id] = _cloneDoc(doc);
    _lastId = id;
    return doc;
  }

  @override
  Future<BoardDocument?> loadBoard(String id) async {
    final doc = _store[id];
    return doc == null ? null : _cloneDoc(doc);
  }

  @override
  Future<List<Stroke>> loadPreviewStrokes(
    String id, {
    int maxStrokes = 200,
  }) async {
    final doc = _store[id];
    if (doc == null) return const [];
    if (doc.strokes.length <= maxStrokes) return List<Stroke>.from(doc.strokes);
    return doc.strokes.sublist(0, maxStrokes);
  }

  @override
  Future<void> saveBoard(BoardDocument doc, {bool notifySync = true}) async {
    _store[doc.id] = _cloneDoc(doc);
    if (notifySync) onBoardSaved?.call(doc.id);
  }

  @override
  Future<BoardDocument> duplicateBoard(String sourceId) async {
    final source = _store[sourceId]!;
    final copy = await createBoard(
      title: '${source.title} 副本',
      paperStyle: source.paperStyle,
      darkCanvas: source.darkCanvas,
    );
    copy.strokes = List<Stroke>.from(source.strokes);
    _store[copy.id] = _cloneDoc(copy);
    return copy;
  }

  @override
  Future<void> renameBoard(String id, String title) async {
    final doc = _store[id];
    if (doc == null) return;
    doc.title = title.trim();
  }

  @override
  Future<void> deleteBoard(String id, {bool notifySync = true}) async {
    _store.remove(id);
    if (_lastId == id) {
      _lastId = _store.isNotEmpty ? _store.keys.first : null;
    }
    if (notifySync) onBoardDeleted?.call(id);
  }

  @override
  Future<BoardDocument> importBoard(BoardDocument imported) async {
    final created = await createBoard(
      title: imported.title,
      paperStyle: imported.paperStyle,
      darkCanvas: imported.darkCanvas,
    );
    created.strokes = List<Stroke>.from(imported.strokes);
    _store[created.id] = _cloneDoc(created);
    return created;
  }
}

void main() {
  testWidgets(
    'launches directly into whiteboard, draws with stylus, undoes, and opens gallery',
    (tester) async {
      final repo = _InMemoryBoardRepository();
      final doc = BoardDocument(
        id: 'init-1',
        title: '首张白板',
        paperStyle: PaperStyle.dotGrid,
        darkCanvas: false,
        viewport: const BoardViewportData(),
        strokes: <Stroke>[],
        createdAtMs: 1,
        updatedAtMs: 1,
      );
      await repo.saveBoard(doc);
      final vp = ViewportController();
      final ctrl = BoardController(
        document: doc,
        viewport: vp,
        repository: repo,
      );
      addTearDown(() {
        ctrl.dispose();
        vp.dispose();
      });

      await tester.pumpWidget(
        Board17App(
          repository: repo,
          initialController: ctrl,
          initialViewport: vp,
        ),
      );
      await tester.pump();

      expect(find.text('首张白板'), findsOneWidget);

      // Draw a stroke using stylus events.
      final gesture = await tester.startGesture(
        const Offset(200, 260),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveTo(const Offset(280, 300));
      await gesture.moveTo(const Offset(360, 280));
      await gesture.up();
      await tester.pump();

      expect(ctrl.document.strokes.length, equals(1));
      expect(ctrl.stylusOnlyMode, isTrue);

      // Undo button removes the stroke.
      await tester.tap(find.byTooltip('撤销 (Cmd/Ctrl+Z)'));
      await tester.pump();
      expect(ctrl.document.strokes, isEmpty);

      // Redo button brings it back.
      await tester.tap(find.byTooltip('重做 (Cmd/Ctrl+Shift+Z)'));
      await tester.pump();
      expect(ctrl.document.strokes.length, equals(1));

      // Open gallery and create a new board.
      await tester.tap(find.byTooltip('全部白板'));
      await tester.pumpAndSettle();
      expect(find.text('17board'), findsOneWidget);

      await tester.tap(find.text('新建'));
      await tester.pumpAndSettle();
      expect(ctrl.document.id, isNot(equals('init-1')));
      expect(ctrl.document.strokes, isEmpty);

      // Flush pending toast / autosave timers.
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'cancels provisional finger stroke cleanly when second finger pinches',
    (tester) async {
      final repo = _InMemoryBoardRepository();
      final doc = BoardDocument(
        id: 'pinch-1',
        title: '双指测试',
        paperStyle: PaperStyle.dotGrid,
        darkCanvas: false,
        viewport: const BoardViewportData(),
        strokes: <Stroke>[],
        createdAtMs: 1,
        updatedAtMs: 1,
      );
      await repo.saveBoard(doc);
      final vp = ViewportController();
      final ctrl = BoardController(
        document: doc,
        viewport: vp,
        repository: repo,
      );
      addTearDown(() {
        ctrl.dispose();
        vp.dispose();
      });

      await tester.pumpWidget(
        Board17App(
          repository: repo,
          initialController: ctrl,
          initialViewport: vp,
        ),
      );
      await tester.pump();
      expect(ctrl.stylusOnlyMode, isFalse);

      // First finger touches down (creates provisional stroke).
      final g1 = await tester.startGesture(
        const Offset(300, 300),
        pointer: 1,
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 40));

      // Second finger touches down within provisional window -> pinch zoom.
      final g2 = await tester.startGesture(
        const Offset(400, 300),
        pointer: 2,
        kind: PointerDeviceKind.touch,
      );
      await g1.moveTo(const Offset(240, 300));
      await g2.moveTo(const Offset(460, 300));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();

      expect(ctrl.document.strokes, isEmpty);
      expect(ctrl.activeStroke.value, isNull);
      expect(vp.scale, greaterThan(1.1));

      // Flush pending toast / autosave timers.
      await tester.pump(const Duration(seconds: 3));
    },
  );
}
