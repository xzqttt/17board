import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:board17/models/board.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/storage/content_hash.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SHA-256 helper', () {
    test('matches standard FIPS 180-4 test vectors', () {
      expect(
        sha256Hex(Uint8List(0)),
        equals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      );
      expect(
        sha256Hex(Uint8List.fromList(utf8.encode('abc'))),
        equals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'),
      );
    });
  });

  group('BoardItem Schema v2 models', () {
    test('round-trips all 5 BoardItem kinds via JSON', () {
      final items = <BoardItem>[
        const StickyNoteItem(
          id: 'n1',
          x: 10,
          y: 20,
          width: 196,
          height: 196,
          rotation: 0.25,
          zIndex: 1,
          groupId: 'g1',
          text: '核心想法',
          colorValue: 0xFFFFF3A3,
          bold: true,
          createdAtMs: 100,
          updatedAtMs: 120,
          rev: 2,
        ),
        const TextItem(
          id: 't1',
          x: 50,
          y: 60,
          width: 240,
          height: 48,
          text: '标题文字',
          fontSize: 24,
          italic: true,
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
        const ShapeItem(
          id: 's1',
          x: 200,
          y: 100,
          width: 160,
          height: 100,
          shapeKind: ShapeKind.diamond,
          text: '判断',
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
        const ConnectorItem(
          id: 'c1',
          startX: 100,
          startY: 100,
          endX: 300,
          endY: 220,
          startItemId: 'n1',
          startAnchor: AnchorSide.right,
          endItemId: 's1',
          endAnchor: AnchorSide.left,
          style: ConnectorStyle.curved,
          label: '推进',
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
        const ImageItem(
          id: 'img1',
          x: 400,
          y: 40,
          width: 320,
          height: 200,
          assetHash: 'deadbeef',
          relativePath: 'assets/deadbeef.png',
          originalWidth: 640,
          originalHeight: 400,
          createdAtMs: 100,
          updatedAtMs: 100,
        ),
      ];

      final doc = BoardDocument(
        id: 'b2',
        title: 'Freeform v2',
        paperStyle: PaperStyle.dotGrid,
        darkCanvas: false,
        viewport: const BoardViewportData(panX: 10, panY: 20, scale: 1.2),
        strokes: const [],
        items: items,
        createdAtMs: 1,
        updatedAtMs: 2,
        rev: 5,
        deviceId: 'dev-1',
        deletedIds: {'old-1': 99},
      );

      final restored = BoardDocument.fromJson(
        jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>,
      );
      expect(restored.schemaVersion, equals(2));
      expect(restored.rev, equals(5));
      expect(restored.deviceId, equals('dev-1'));
      expect(restored.deletedIds['old-1'], equals(99));
      expect(restored.items.length, equals(5));

      final note = restored.items[0] as StickyNoteItem;
      expect(note.text, equals('核心想法'));
      expect(note.groupId, equals('g1'));
      expect(note.rotation, closeTo(0.25, 0.001));

      final conn = restored.items[3] as ConnectorItem;
      expect(conn.style, equals(ConnectorStyle.curved));
      expect(conn.startItemId, equals('n1'));
      expect(conn.label, equals('推进'));
    });

    test('computes rotated AABB, anchor coordinates, and inverse-rotated hit test', () {
      const item = ShapeItem(
        id: 'rot-1',
        x: 0,
        y: 0,
        width: 100,
        height: 40,
        rotation: math.pi / 2,
        createdAtMs: 1,
        updatedAtMs: 1,
      );
      expect(item.bounds.width, closeTo(40, 0.01));
      expect(item.bounds.height, closeTo(100, 0.01));
      final rightAnchor = item.anchorPoint(AnchorSide.right);
      expect(rightAnchor.dx, closeTo(50, 0.01));
      expect(rightAnchor.dy, closeTo(70, 0.01));
      expect(item.containsWorldPoint(const Offset(50, 60)), isTrue);
      expect(item.containsWorldPoint(const Offset(95, 20)), isFalse);
    });

    test('loads legacy v1 board JSON without items/rev/deletedIds cleanly', () {
      final v1 = <String, dynamic>{
        'schemaVersion': 1,
        'id': 'legacy-1',
        'title': '旧画板',
        'paperStyle': 'dotGrid',
        'darkCanvas': false,
        'viewport': {'panX': 0, 'panY': 0, 'scale': 1.0},
        'createdAt': 10,
        'updatedAt': 20,
        'strokes': [
          {
            'id': 's1',
            'tool': 'pen',
            'color': 0xFF1C1C1E,
            'size': 3.0,
            'opacity': 1.0,
            'createdAt': 10,
            'pts': [
              [0, 0, 0.5, 0, 10],
              [40, 20, 0.6, 0, 20],
            ],
          },
        ],
      };
      final doc = BoardDocument.fromJson(v1);
      expect(doc.strokes.length, equals(1));
      expect(doc.items, isEmpty);
      expect(doc.rev, equals(1));
      expect(doc.deletedIds, isEmpty);
    });
  });
}
