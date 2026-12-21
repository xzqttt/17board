import 'stroke.dart';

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
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String title;
  final PaperStyle paperStyle;
  final bool darkCanvas;
  final int strokeCount;
  final int createdAtMs;
  final int updatedAtMs;

  BoardMeta copyWith({
    String? title,
    PaperStyle? paperStyle,
    bool? darkCanvas,
    int? strokeCount,
    int? updatedAtMs,
  }) {
    return BoardMeta(
      id: id,
      title: title ?? this.title,
      paperStyle: paperStyle ?? this.paperStyle,
      darkCanvas: darkCanvas ?? this.darkCanvas,
      strokeCount: strokeCount ?? this.strokeCount,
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
    required this.createdAtMs,
    required this.updatedAtMs,
    this.schemaVersion = currentSchemaVersion,
  });

  static const int currentSchemaVersion = 1;

  final String id;
  String title;
  PaperStyle paperStyle;
  bool darkCanvas;
  BoardViewportData viewport;
  List<Stroke> strokes;
  final int createdAtMs;
  int updatedAtMs;
  final int schemaVersion;

  BoardMeta toMeta() => BoardMeta(
        id: id,
        title: title,
        paperStyle: paperStyle,
        darkCanvas: darkCanvas,
        strokeCount: strokes.length,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'id': id,
        'title': title,
        'paperStyle': paperStyle.name,
        'darkCanvas': darkCanvas,
        'viewport': viewport.toJson(),
        'createdAt': createdAtMs,
        'updatedAt': updatedAtMs,
        'strokes': strokes.map((s) => s.toJson()).toList(growable: false),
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
    final now = DateTime.now().millisecondsSinceEpoch;
    return BoardDocument(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '未命名白板',
      paperStyle: PaperStyle.fromName(json['paperStyle'] as String?),
      darkCanvas: (json['darkCanvas'] as bool?) ?? false,
      viewport: BoardViewportData.fromJson(
        json['viewport'] is Map<String, dynamic>
            ? json['viewport'] as Map<String, dynamic>
            : null,
      ),
      strokes: strokes,
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
    );
  }
}
