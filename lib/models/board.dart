import 'dart:ui' as ui;

import 'board_item.dart';
import 'stroke.dart';

double _r2Board(double v) => v.isFinite ? (v * 100).roundToDouble() / 100 : 0.0;

class BoardScene {
  const BoardScene({
    required this.id,
    required this.title,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String title;
  final double left;
  final double top;
  final double width;
  final double height;
  final int createdAtMs;
  final int updatedAtMs;

  ui.Rect get worldRect => ui.Rect.fromLTWH(left, top, width, height);

  BoardScene copyWith({
    String? id,
    String? title,
    double? left,
    double? top,
    double? width,
    double? height,
    int? createdAtMs,
    int? updatedAtMs,
  }) {
    return BoardScene(
      id: id ?? this.id,
      title: title ?? this.title,
      left: left ?? this.left,
      top: top ?? this.top,
      width: (width ?? this.width).clamp(16.0, 200000.0),
      height: (height ?? this.height).clamp(16.0, 200000.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'x': _r2Board(left),
        'y': _r2Board(top),
        'w': _r2Board(width),
        'h': _r2Board(height),
        'createdAt': createdAtMs,
        'updatedAt': updatedAtMs,
      };

  factory BoardScene.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final w = ((json['w'] as num?)?.toDouble() ?? 800.0).clamp(16.0, 200000.0);
    final h = ((json['h'] as num?)?.toDouble() ?? 600.0).clamp(16.0, 200000.0);
    return BoardScene(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '场景',
      left: (json['x'] as num?)?.toDouble() ?? 0.0,
      top: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: w,
      height: h,
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
    );
  }
}

class BoardViewportData {
  const BoardViewportData({
    this.panX = 0.0,
    this.panY = 0.0,
    this.scale = 1.0,
  });

  final double panX;
  final double panY;
  final double scale;

  Map<String, dynamic> toJson() => {
        'panX': panX.isFinite ? (panX * 100).roundToDouble() / 100 : 0.0,
        'panY': panY.isFinite ? (panY * 100).roundToDouble() / 100 : 0.0,
        'scale': scale.isFinite ? (scale * 10000).roundToDouble() / 10000 : 1.0,
      };

  factory BoardViewportData.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const BoardViewportData();
    final panX = (json['panX'] as num?)?.toDouble() ?? 0.0;
    final panY = (json['panY'] as num?)?.toDouble() ?? 0.0;
    final scale = (json['scale'] as num?)?.toDouble() ?? 1.0;
    return BoardViewportData(
      panX: panX.isFinite ? panX : 0.0,
      panY: panY.isFinite ? panY : 0.0,
      scale: scale.isFinite ? scale.clamp(0.15, 8.0) : 1.0,
    );
  }
}

class BoardMeta {
  const BoardMeta({
    required this.id,
    required this.title,
    required this.paperStyle,
    required this.darkCanvas,
    required this.strokeCount,
    this.itemCount = 0,
    this.sceneCount = 0,
    this.starred = false,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String title;
  final PaperStyle paperStyle;
  final bool darkCanvas;
  final int strokeCount;
  final int itemCount;
  final int sceneCount;
  final bool starred;
  final int createdAtMs;
  final int updatedAtMs;

  BoardMeta copyWith({
    String? title,
    PaperStyle? paperStyle,
    bool? darkCanvas,
    int? strokeCount,
    int? itemCount,
    int? sceneCount,
    bool? starred,
    int? updatedAtMs,
  }) {
    return BoardMeta(
      id: id,
      title: title ?? this.title,
      paperStyle: paperStyle ?? this.paperStyle,
      darkCanvas: darkCanvas ?? this.darkCanvas,
      strokeCount: strokeCount ?? this.strokeCount,
      itemCount: itemCount ?? this.itemCount,
      sceneCount: sceneCount ?? this.sceneCount,
      starred: starred ?? this.starred,
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'paperStyle': paperStyle.name,
        'darkCanvas': darkCanvas,
        'strokeCount': strokeCount,
        if (itemCount > 0) 'itemCount': itemCount,
        if (sceneCount > 0) 'sceneCount': sceneCount,
        if (starred) 'starred': true,
        'createdAt': createdAtMs,
        'updatedAt': updatedAtMs,
      };

  factory BoardMeta.fromJson(Map<String, dynamic> json) {
    return BoardMeta(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '未命名白板',
      paperStyle: PaperStyle.fromName(json['paperStyle'] as String?),
      darkCanvas: (json['darkCanvas'] as bool?) ?? false,
      strokeCount: (json['strokeCount'] as num?)?.toInt() ?? 0,
      itemCount: (json['itemCount'] as num?)?.toInt() ?? 0,
      sceneCount: (json['sceneCount'] as num?)?.toInt() ?? 0,
      starred: (json['starred'] as bool?) ?? false,
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class BoardDocument {
  BoardDocument({
    required this.id,
    required this.title,
    required this.paperStyle,
    required this.darkCanvas,
    required this.viewport,
    required this.strokes,
    List<BoardItem>? items,
    List<BoardScene>? scenes,
    this.starred = false,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.schemaVersion = currentSchemaVersion,
    this.rev = 1,
    this.deviceId = '',
    Map<String, int>? deletedIds,
  })  : items = items ?? <BoardItem>[],
        scenes = scenes ?? <BoardScene>[],
        deletedIds = deletedIds ?? <String, int>{};

  static const int currentSchemaVersion = 2;

  final String id;
  String title;
  PaperStyle paperStyle;
  bool darkCanvas;
  BoardViewportData viewport;
  List<Stroke> strokes;
  List<BoardItem> items;
  List<BoardScene> scenes;
  bool starred;
  final int createdAtMs;
  int updatedAtMs;
  final int schemaVersion;
  int rev;
  String deviceId;
  Map<String, int> deletedIds;

  BoardMeta toMeta() => BoardMeta(
        id: id,
        title: title,
        paperStyle: paperStyle,
        darkCanvas: darkCanvas,
        strokeCount: strokes.length,
        itemCount: items.length,
        sceneCount: scenes.length,
        starred: starred,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'id': id,
        'title': title,
        'paperStyle': paperStyle.name,
        'darkCanvas': darkCanvas,
        if (starred) 'starred': true,
        'viewport': viewport.toJson(),
        'createdAt': createdAtMs,
        'updatedAt': updatedAtMs,
        'rev': rev,
        if (deviceId.isNotEmpty) 'deviceId': deviceId,
        if (deletedIds.isNotEmpty) 'deletedIds': deletedIds,
        'strokes': strokes.map((s) => s.toJson()).toList(growable: false),
        'items': items.map((item) => item.toJson()).toList(growable: false),
        if (scenes.isNotEmpty)
          'scenes': scenes.map((sc) => sc.toJson()).toList(growable: false),
      };

  factory BoardDocument.fromJson(Map<String, dynamic> json) {
    final rawStrokes = json['strokes'];
    final strokes = rawStrokes is List
        ? rawStrokes
            .whereType<Map<String, dynamic>>()
            .map(Stroke.fromJson)
            .where((s) => s.id.isNotEmpty && s.points.isNotEmpty)
            .toList(growable: true)
        : <Stroke>[];
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map<String, dynamic>>()
            .map(BoardItem.fromJson)
            .whereType<BoardItem>()
            .toList(growable: true)
        : <BoardItem>[];
    final rawScenes = json['scenes'];
    final scenes = rawScenes is List
        ? rawScenes
            .whereType<Map<String, dynamic>>()
            .map(BoardScene.fromJson)
            .where((sc) => sc.id.isNotEmpty)
            .toList(growable: true)
        : <BoardScene>[];
    final rawDeleted = json['deletedIds'];
    final deletedIds = <String, int>{};
    if (rawDeleted is Map) {
      rawDeleted.forEach((k, v) {
        if (k is String && v is num) {
          deletedIds[k] = v.toInt();
        }
      });
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return BoardDocument(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '未命名白板',
      paperStyle: PaperStyle.fromName(json['paperStyle'] as String?),
      darkCanvas: (json['darkCanvas'] as bool?) ?? false,
      starred: (json['starred'] as bool?) ?? false,
      viewport: BoardViewportData.fromJson(
        json['viewport'] is Map<String, dynamic>
            ? json['viewport'] as Map<String, dynamic>
            : null,
      ),
      strokes: strokes,
      items: items,
      scenes: scenes,
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      deviceId: (json['deviceId'] as String?) ?? '',
      deletedIds: deletedIds,
    );
  }
}
