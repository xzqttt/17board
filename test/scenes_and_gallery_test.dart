import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/device_role.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/storage/board_repository.dart';
import 'package:board17/ui/screens/boards_gallery_screen.dart';
import 'package:board17/ui/screens/whiteboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BoardController _makeController({String id = 'sc-1'}) {
  final doc = BoardDocument(
    id: id,
    title: '场景测试',
    paperStyle: PaperStyle.dotGrid,
    darkCanvas: false,
    viewport: const BoardViewportData(),
    strokes: <Stroke>[],
    createdAtMs: 1,
    updatedAtMs: 1,
  );
  return BoardController(document: doc, viewport: ViewportController());
}

void main() {
  group('BoardScene & Image styling', () {
    test('BoardScene round-trips JSON and adapts camera across iPad/iPhone sizes', () {
      const scene = BoardScene(
        id: 'scene-a',
        title: '概览',
        left: 100,
        top: 200,
        width: 1024,
        height: 768,
        createdAtMs: 10,
        updatedAtMs: 20,
      );
      final doc = BoardDocument(
        id: 'b-sc',
        title: 'Multi Scene',
        paperStyle: PaperStyle.dotGrid,
        darkCanvas: false,
        viewport: const BoardViewportData(),
        strokes: const [],
        scenes: [scene],
        starred: true,
        createdAtMs: 1,
        updatedAtMs: 2,
      );
      final restored = BoardDocument.fromJson(
        jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>,
      );
      expect(restored.starred, isTrue);
      expect(restored.scenes.length, equals(1));
      expect(restored.scenes.single.title, equals('概览'));
      expect(restored.toMeta().sceneCount, equals(1));
      expect(restored.toMeta().starred, isTrue);

      final ctrl = BoardController(document: restored, viewport: ViewportController());
      addTearDown(() {
        ctrl.viewport.dispose();
        ctrl.dispose();
      });

      final phoneCam = ctrl.computeSceneCamera(restored.scenes.single, const Size(390, 844));
      expect(phoneCam.scale.isFinite, isTrue);
      expect(phoneCam.scale, lessThan(0.5));
      expect(phoneCam.pan.dx.isFinite, isTrue);
      final mappedCenter = restored.scenes.single.worldRect.center * phoneCam.scale + phoneCam.pan;
      expect(mappedCenter.dx, closeTo(195, 1.0));
      expect(mappedCenter.dy, closeTo(422, 1.0));
    });

    test('scene add, rename, update, reorder, and delete maintain active index', () {
      final ctrl = _makeController();
      addTearDown(() {
        ctrl.viewport.dispose();
        ctrl.dispose();
      });

      final s1 = ctrl.addSceneFromViewport(const Size(1024, 768), title: '第一章');
      ctrl.viewport.panBy(const Offset(-400, -200));
      final s2 = ctrl.addSceneFromViewport(const Size(1024, 768), title: '第二章');
      expect(ctrl.scenes.length, equals(2));
      expect(ctrl.activeSceneIndex, equals(1));

      ctrl.renameScene(s1.id, '导论');
      expect(ctrl.scenes.first.title, equals('导论'));

      ctrl.viewport.panBy(const Offset(-100, 0));
      ctrl.updateSceneViewport(s2.id, const Size(1024, 768));
      expect(ctrl.scenes[1].left, greaterThan(s1.left));

      ctrl.reorderScene(1, 0);
      expect(ctrl.scenes.first.id, equals(s2.id));
      expect(ctrl.activeSceneIndex, equals(0));

      ctrl.deleteScene(s2.id);
      expect(ctrl.scenes.length, equals(1));
      expect(ctrl.activeSceneIndex, equals(0));
    });

    test('ImageItem cornerRadius, border, shadow, and resetAspectRatio undo cleanly', () async {
      final ctrl = _makeController();
      addTearDown(() {
        ctrl.viewport.dispose();
        ctrl.dispose();
      });

      final img = await ctrl.addImageItem(
        Uint8List.fromList([1, 2, 3]),
        ext: 'png',
        center: const Offset(200, 200),
        naturalWidth: 800,
        naturalHeight: 400,
      );
      expect(img, isNotNull);

      // Simulate stretched height, then restore natural 2:1 ratio.
      ctrl.beginSelectionTransform();
      ctrl.updateSelectionTransform(resizeRect: Rect.fromLTWH(img!.x, img.y, 200, 200));
      ctrl.endSelectionTransform();
      ctrl.updateSelectedItemStyle(
        cornerRadius: 28.0,
        borderColorValue: 0xFF0A84FF,
        shadow: false,
        resetAspectRatio: true,
      );
      final updated = ctrl.itemById(img.id) as ImageItem;
      expect(updated.cornerRadius, closeTo(28.0, 0.01));
      expect(updated.borderColorValue, equals(0xFF0A84FF));
      expect(updated.shadow, isFalse);
      expect(updated.height, closeTo(100.0, 0.5));

      expect(ctrl.undo(), isTrue);
      final reverted = ctrl.itemById(img.id) as ImageItem;
      expect(reverted.cornerRadius, closeTo(12.0, 0.01));
      expect(reverted.shadow, isTrue);
    });

    test('BoardRepository.toggleStarBoard persists starred flag', () async {
      final tmp = await Directory.systemTemp.createTemp('board17_star_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });
      final repo = BoardRepository(overrideDir: tmp);
      final b = await repo.createBoard(title: '重点白板');
      expect(b.starred, isFalse);
      final starred = await repo.toggleStarBoard(b.id);
      expect(starred, isTrue);
      final metas = await repo.listBoards();
      expect(metas.single.starred, isTrue);
    });
  });

  group('Scenes & Gallery UI', () {
    testWidgets('WhiteboardScreen captures scene and navigates via ScenesDrawerPopover', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ctrl = _makeController();
      addTearDown(() {
        ctrl.viewport.dispose();
        ctrl.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: WhiteboardScreen(
            controller: ctrl,
            viewport: ctrl.viewport,
            deviceRoleOverride: DeviceRole.tablet,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('场景'));
      await tester.pump();
      expect(find.text('保存当前视口'), findsOneWidget);

      await tester.tap(find.text('保存当前视口'));
      await tester.pump();
      expect(ctrl.scenes.length, equals(1));
      expect(find.text('1/1 · 场景 1'), findsOneWidget);

      ctrl.viewport.panBy(const Offset(-300, -150));
      await tester.tap(find.text('场景 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(ctrl.viewport.pan.dx, closeTo(0, 60));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('BoardsGalleryScreen searches and filters starred boards', (tester) async {
      final repo = _InMemoryGalleryRepo();
      final a = await repo.createBoard(title: '产品路线图');
      await repo.createBoard(title: '会议草稿');
      await repo.toggleStarBoard(a.id);

      await tester.pumpWidget(
        MaterialApp(
          home: BoardsGalleryScreen(
            repository: repo,
            currentBoardId: a.id,
            onOpenBoard: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('产品路线图'), findsOneWidget);
      expect(find.text('会议草稿'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '路线');
      await tester.pump();
      expect(find.text('产品路线图'), findsOneWidget);
      expect(find.text('会议草稿'), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('收藏'));
      await tester.pump();
      expect(find.text('产品路线图'), findsOneWidget);
      expect(find.text('会议草稿'), findsNothing);
    });
  });
}

class _InMemoryGalleryRepo extends BoardRepository {
  final Map<String, BoardDocument> _store = <String, BoardDocument>{};
  int _seq = 1;

  @override
  Future<List<BoardMeta>> listBoards() async {
    return _store.values.map((d) => d.toMeta()).toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  @override
  Future<BoardDocument> createBoard({
    String title = '未命名白板',
    PaperStyle paperStyle = PaperStyle.dotGrid,
    bool darkCanvas = false,
  }) async {
    final id = 'gal-${_seq++}';
    final now = DateTime.now().millisecondsSinceEpoch + _seq;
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
    _store[id] = doc;
    return doc;
  }

  @override
  Future<BoardDocument?> loadBoard(String id) async => _store[id];

  @override
  Future<({List<Stroke> strokes, List<BoardItem> items})> loadPreview(
    String id, {
    int maxStrokes = 200,
    int maxItems = 100,
  }) async {
    final doc = _store[id];
    if (doc == null) return (strokes: const <Stroke>[], items: const <BoardItem>[]);
    return (strokes: doc.strokes, items: doc.items);
  }

  @override
  Future<bool> toggleStarBoard(String id) async {
    final doc = _store[id];
    if (doc == null) return false;
    doc.starred = !doc.starred;
    return doc.starred;
  }
}
