import 'dart:io';
import 'dart:typed_data';

import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/device_role.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/storage/board_merger.dart';
import 'package:board17/storage/board_repository.dart';
import 'package:board17/storage/content_hash.dart';
import 'package:board17/storage/sync_coordinator.dart';
import 'package:board17/ui/screens/whiteboard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Stroke _makeStroke(String id, int createdAt, {int? updatedAt, int zIndex = 0}) {
  return Stroke(
    id: id,
    tool: PenTool.pen,
    colorValue: 0xFF0A84FF,
    size: 3.0,
    opacity: 1.0,
    points: const [
      StrokePoint(x: 10, y: 10),
      StrokePoint(x: 40, y: 30),
    ],
    createdAtMs: createdAt,
    updatedAtMs: updatedAt ?? createdAt,
    zIndex: zIndex,
  );
}

void main() {
  group('BoardMerger', () {
    test('merges concurrent elements, honors tombstones and revive, keeps local viewport', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final local = BoardDocument(
        id: 'b1',
        title: 'Local',
        paperStyle: PaperStyle.dotGrid,
        darkCanvas: false,
        viewport: const BoardViewportData(panX: 120, panY: 80, scale: 1.5),
        strokes: [
          _makeStroke('s1', now - 1000, updatedAt: now - 500, zIndex: 1),
          _makeStroke('s2', now - 1000, updatedAt: now, zIndex: 2),
        ],
        items: [
          StickyNoteItem(
            id: 'n1',
            x: 10,
            y: 10,
            width: 180,
            height: 180,
            zIndex: 3,
            createdAtMs: now - 1000,
            updatedAtMs: now - 200,
            rev: 1,
            text: 'old',
            colorValue: stickyPalette[0],
          ),
        ],
        scenes: [
          BoardScene(
            id: 'sc1',
            title: 'One',
            left: 0,
            top: 0,
            width: 500,
            height: 400,
            createdAtMs: now - 1000,
            updatedAtMs: now - 500,
          ),
        ],
        createdAtMs: now - 2000,
        updatedAtMs: now,
        rev: 2,
        deviceId: 'ipad',
      );

      final remote = BoardDocument(
        id: 'b1',
        title: 'Remote Newer',
        paperStyle: PaperStyle.grid,
        darkCanvas: true,
        viewport: const BoardViewportData(panX: -50, panY: -20, scale: 0.4),
        strokes: [
          _makeStroke('s3', now + 100, updatedAt: now + 100, zIndex: 4),
          // Revive s2 would have newer ts; here s1 gets deleted by tombstone.
        ],
        items: [
          StickyNoteItem(
            id: 'n1',
            x: 10,
            y: 10,
            width: 180,
            height: 180,
            zIndex: 3,
            createdAtMs: now - 1000,
            updatedAtMs: now + 200,
            rev: 2,
            text: 'new',
            colorValue: stickyPalette[1],
          ),
        ],
        scenes: [
          BoardScene(
            id: 'sc2',
            title: 'Two',
            left: 600,
            top: 0,
            width: 500,
            height: 400,
            createdAtMs: now + 100,
            updatedAtMs: now + 100,
          ),
        ],
        deletedIds: {'s1': now + 50, 's2': now - 10}, // s2 local edit is newer -> survives!
        createdAtMs: now - 1500,
        updatedAtMs: now + 200,
        rev: 3,
        deviceId: 'iphone',
      );

      final merged = BoardMerger.merge(local, remote, preserveLocalViewport: true, nowMs: now + 500);
      expect(merged.title, 'Remote Newer');
      expect(merged.darkCanvas, isTrue);
      expect(merged.viewport.panX, 120);
      expect(merged.viewport.scale, 1.5);
      expect(merged.strokes.map((s) => s.id).toList(), ['s2', 's3']);
      expect(merged.deletedIds.containsKey('s2'), isFalse);
      expect(merged.deletedIds.containsKey('s1'), isTrue);
      expect((merged.items.single as StickyNoteItem).text, 'new');
      expect(merged.scenes.map((s) => s.id).toSet(), {'sc1', 'sc2'});
      expect(BoardMerger.hasContentDifference(local, merged), isTrue);
      expect(BoardMerger.hasContentDifference(merged, merged), isFalse);
    });
  });

  group('End-to-end 2-client sync via Go server', () {
    Directory? tmpServerDir;
    File? serverBin;
    Process? serverProc;
    int? serverPort;
    HttpOverrides? prevOverrides;

    setUpAll(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final serverSrc = Directory('server');
      if (!serverSrc.existsSync()) return;
      tmpServerDir = await Directory.systemTemp.createTemp('board17_sync_e2e_');
      serverBin = File('${tmpServerDir!.path}${Platform.pathSeparator}board17-sync');
      final buildRes = await Process.run(
        'go',
        ['build', '-o', serverBin!.path, '.'],
        workingDirectory: serverSrc.path,
        environment: {...Platform.environment, 'CGO_ENABLED': '0'},
      );
      if (buildRes.exitCode != 0) {
        throw StateError('go build failed: ${buildRes.stderr}');
      }
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      serverPort = probe.port;
      await probe.close();

      serverProc = await Process.start(
        serverBin!.path,
        ['--listen', '127.0.0.1:$serverPort', '--data-dir', tmpServerDir!.path],
        environment: {
          ...Platform.environment,
          'TOS_ACCESS_KEY': '',
          'TOS_SECRET_KEY': '',
          'TOS_ENDPOINT': '',
          'TOS_REGION': '',
          'TOS_BUCKET': '',
        },
      );
      final client = HttpClient();
      for (var i = 0; i < 40; i++) {
        try {
          final req = await client.getUrl(Uri.parse('http://127.0.0.1:$serverPort/healthz'));
          final resp = await req.close();
          await resp.drain<void>();
          if (resp.statusCode == 200) break;
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      client.close(force: true);
    });

    tearDownAll(() async {
      HttpOverrides.global = prevOverrides;
      serverProc?.kill();
      await serverProc?.exitCode;
      if (tmpServerDir != null && tmpServerDir!.existsSync()) {
        await tmpServerDir!.delete(recursive: true);
      }
    });

    test('pairs two clients, syncs board + CAS image, merges edits, and propagates delete', () async {
      final url = 'http://127.0.0.1:$serverPort';
      final dirA = await Directory.systemTemp.createTemp('board17_a_');
      final dirB = await Directory.systemTemp.createTemp('board17_b_');
      final repoA = BoardRepository(overrideDir: dirA);
      final repoB = BoardRepository(overrideDir: dirB);
      final syncA = SyncCoordinator(repository: repoA);
      final syncB = SyncCoordinator(repository: repoB);

      try {
        await syncA.initialize();
        await syncB.initialize();

        // Client A creates board with stroke + image asset.
        final docA = await repoA.createBoard(title: 'Sync Board');
        final pngBytes = Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
          0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
          0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
          0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
          0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
          0x41, 0xD0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
          0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ]);
        final savedAsset = await repoA.saveImageAsset(pngBytes, ext: 'png');
        final now = DateTime.now().millisecondsSinceEpoch;
        docA.strokes.add(_makeStroke('stroke-a', now));
        docA.items.add(
          ImageItem(
            id: 'img-a',
            x: 20,
            y: 20,
            width: 100,
            height: 100,
            zIndex: 2,
            createdAtMs: now,
            updatedAtMs: now,
            assetHash: savedAsset.hash,
            relativePath: savedAsset.relativePath,
            originalWidth: 1,
            originalHeight: 1,
          ),
        );
        docA.updatedAtMs = now;
        await repoA.saveBoard(docA);

        final pair = await syncA.enableAndCreateSpace(serverUrl: url, deviceName: 'A');
        await syncA.syncNow();

        // Client B joins and pulls board + image asset automatically.
        await syncB.joinSpace(pair.code, serverUrl: url, deviceName: 'B');
        final pulledB = await repoB.loadBoard(docA.id);
        expect(pulledB, isNotNull);
        expect(pulledB!.title, 'Sync Board');
        expect(pulledB.strokes.map((s) => s.id), ['stroke-a']);
        final hydratedBytes = await repoB.loadImageAsset(savedAsset.relativePath);
        expect(hydratedBytes, isNotNull);
        expect(sha256Hex(hydratedBytes!), savedAsset.hash);

        // Client B adds a stroke and syncs back to Client A.
        final later = DateTime.now().millisecondsSinceEpoch + 50;
        pulledB.strokes.add(_makeStroke('stroke-b', later, zIndex: 3));
        pulledB.updatedAtMs = later;
        await repoB.saveBoard(pulledB);
        await syncB.syncNow();
        await syncA.syncNow();

        final refreshedA = await repoA.loadBoard(docA.id);
        expect(refreshedA!.strokes.map((s) => s.id).toSet(), {'stroke-a', 'stroke-b'});

        // Client A deletes board -> Client B removes it on pull.
        await repoA.deleteBoard(docA.id);
        await syncA.syncNow();
        await syncB.syncNow();
        expect(await repoB.loadBoard(docA.id), isNull);
      } finally {
        syncA.dispose();
        syncB.dispose();
        await dirA.delete(recursive: true);
        await dirB.delete(recursive: true);
      }
    });
  });

  group('Sync UI', () {
    testWidgets('cloud button fits phone and desktop and opens pairing dialog', (tester) async {
      for (final (size, role) in [
        (const Size(390, 844), DeviceRole.phone),
        (const Size(1280, 800), DeviceRole.desktop),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = BoardDocument(
          id: 'ui-sync',
          title: 'Sync UI',
          paperStyle: PaperStyle.dotGrid,
          darkCanvas: false,
          viewport: const BoardViewportData(),
          strokes: const [],
          createdAtMs: 1,
          updatedAtMs: 1,
        );
        final vp = ViewportController();
        final ctrl = BoardController(document: doc, viewport: vp);
        final repo = BoardRepository();
        final sync = SyncCoordinator(repository: repo);

        await tester.pumpWidget(
          MaterialApp(
            home: WhiteboardScreen(
              controller: ctrl,
              viewport: vp,
              deviceRoleOverride: role,
              syncCoordinator: sync,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byIcon(Icons.cloud_off_outlined));
        await tester.pumpAndSettle();
        expect(find.text('五端实时云同步'), findsOneWidget);
        expect(find.text('开启五端云同步（创建新空间）'), findsOneWidget);
        expect(find.text('加入'), findsOneWidget);

        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        sync.dispose();
        ctrl.dispose();
        vp.dispose();
      }
    });
  });
}
