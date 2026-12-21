import 'dart:math' as math;
import 'dart:ui' as ui;

enum BoardItemKind {
  stickyNote,
  text,
  shape,
  connector,
  image;

  static BoardItemKind fromName(String? name) {
    for (final k in BoardItemKind.values) {
      if (k.name == name) return k;
    }
    return BoardItemKind.stickyNote;
  }
}

enum ShapeKind {
  rectangle,
  roundedRect,
  ellipse,
  diamond,
  triangle,
  star,
  arrowRight,
  pill;

  static ShapeKind fromName(String? name) {
    for (final k in ShapeKind.values) {
      if (k.name == name) return k;
    }
    return ShapeKind.roundedRect;
  }

  String get label => switch (this) {
        ShapeKind.rectangle => '矩形',
        ShapeKind.roundedRect => '圆角矩形',
        ShapeKind.ellipse => '圆形/椭圆',
        ShapeKind.diamond => '菱形',
        ShapeKind.triangle => '三角形',
        ShapeKind.star => '星形',
        ShapeKind.arrowRight => '箭头块',
        ShapeKind.pill => '胶囊',
      };
}

enum ConnectorStyle {
  straight,
  elbow,
  curved;

  static ConnectorStyle fromName(String? name) {
    for (final s in ConnectorStyle.values) {
      if (s.name == name) return s;
    }
    return ConnectorStyle.straight;
  }
}

enum ConnectorEndpointStyle {
  none,
  arrow,
  dot;

  static ConnectorEndpointStyle fromName(String? name) {
    for (final s in ConnectorEndpointStyle.values) {
      if (s.name == name) return s;
    }
    return ConnectorEndpointStyle.none;
  }
}

enum AnchorSide {
  top,
  right,
  bottom,
  left,
  center;

  static AnchorSide? fromName(String? name) {
    if (name == null) return null;
    for (final a in AnchorSide.values) {
      if (a.name == name) return a;
    }
    return null;
  }
}

enum TextAlignMode {
  left,
  center,
  right;

  static TextAlignMode fromName(String? name) {
    for (final a in TextAlignMode.values) {
      if (a.name == name) return a;
    }
    return TextAlignMode.center;
  }

  ui.TextAlign toUiTextAlign() => switch (this) {
        TextAlignMode.left => ui.TextAlign.left,
        TextAlignMode.center => ui.TextAlign.center,
        TextAlignMode.right => ui.TextAlign.right,
      };
}

const List<int> stickyPalette = [
  0xFFFFF3A3, // Lemon yellow
  0xFFFFD1DC, // Soft pink
  0xFFCBE8FF, // Sky blue
  0xFFCFF5D2, // Mint green
  0xFFE5D4FF, // Lavender
  0xFFFFE0B5, // Warm peach
  0xFFECEEF2, // Neutral paper gray
];

double _r2(double v) => v.isFinite ? (v * 100).roundToDouble() / 100 : 0.0;
double _r4(double v) => v.isFinite ? (v * 10000).roundToDouble() / 10000 : 0.0;

ui.Offset rotateOffset(ui.Offset point, ui.Offset pivot, double angleRad) {
  if (angleRad.abs() < 1e-6) return point;
  final c = math.cos(angleRad);
  final s = math.sin(angleRad);
  final dx = point.dx - pivot.dx;
  final dy = point.dy - pivot.dy;
  return ui.Offset(pivot.dx + dx * c - dy * s, pivot.dy + dx * s + dy * c);
}

double _distToSegment(ui.Offset p, ui.Offset a, ui.Offset b) {
  final ab = b - a;
  final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
  if (lenSq < 1e-8) return (p - a).distance;
  final t = (((p.dx - a.dx) * ab.dx) + ((p.dy - a.dy) * ab.dy)) / lenSq;
  final proj = ui.Offset(
    a.dx + ab.dx * t.clamp(0.0, 1.0),
    a.dy + ab.dy * t.clamp(0.0, 1.0),
  );
  return (p - proj).distance;
}

sealed class BoardItem {
  const BoardItem({
    required this.id,
    required this.kind,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0.0,
    this.zIndex = 0,
    this.groupId,
    this.locked = false,
    this.opacity = 1.0,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.rev = 1,
  });

  final String id;
  final BoardItemKind kind;
  final double x;
  final double y;
  final double width;
  final double height;
  final double rotation;
  final int zIndex;
  final String? groupId;
  final bool locked;
  final double opacity;
  final int createdAtMs;
  final int updatedAtMs;
  final int rev;

  ui.Rect get rect => ui.Rect.fromLTWH(x, y, width, height);

  ui.Offset get center => ui.Offset(x + width * 0.5, y + height * 0.5);

  ui.Rect get bounds {
    if (rotation.abs() < 1e-5) return rect;
    final c = center;
    final corners = [
      rotateOffset(rect.topLeft, c, rotation),
      rotateOffset(rect.topRight, c, rotation),
      rotateOffset(rect.bottomRight, c, rotation),
      rotateOffset(rect.bottomLeft, c, rotation),
    ];
    var minX = corners.first.dx;
    var minY = corners.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < corners.length; i++) {
      final p = corners[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }
    return ui.Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  ui.Offset anchorPoint(AnchorSide side) {
    final local = switch (side) {
      AnchorSide.top => ui.Offset(x + width * 0.5, y),
      AnchorSide.right => ui.Offset(x + width, y + height * 0.5),
      AnchorSide.bottom => ui.Offset(x + width * 0.5, y + height),
      AnchorSide.left => ui.Offset(x, y + height * 0.5),
      AnchorSide.center => center,
    };
    return rotateOffset(local, center, rotation);
  }

  bool containsWorldPoint(ui.Offset worldPoint, {double tolerance = 4.0}) {
    final local = rotateOffset(worldPoint, center, -rotation);
    return rect.inflate(tolerance).contains(local);
  }

  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  });

  Map<String, dynamic> baseJson() => {
        'id': id,
        'kind': kind.name,
        'x': _r2(x),
        'y': _r2(y),
        'w': _r2(width),
        'h': _r2(height),
        if (rotation.abs() > 1e-5) 'rot': _r4(rotation),
        if (zIndex != 0) 'z': zIndex,
        if (groupId != null) 'gid': groupId,
        if (locked) 'locked': true,
        if ((opacity - 1.0).abs() > 1e-3) 'op': _r2(opacity),
        'createdAt': createdAtMs,
        'updatedAt': updatedAtMs,
        if (rev != 1) 'rev': rev,
      };

  Map<String, dynamic> toJson();

  static BoardItem? fromJson(Map<String, dynamic> json) {
    final kind = BoardItemKind.fromName(json['kind'] as String?);
    final id = (json['id'] as String?) ?? '';
    if (id.isEmpty) return null;
    return switch (kind) {
      BoardItemKind.stickyNote => StickyNoteItem.fromJson(json),
      BoardItemKind.text => TextItem.fromJson(json),
      BoardItemKind.shape => ShapeItem.fromJson(json),
      BoardItemKind.connector => ConnectorItem.fromJson(json),
      BoardItemKind.image => ImageItem.fromJson(json),
    };
  }
}

final class StickyNoteItem extends BoardItem {
  const StickyNoteItem({
    required super.id,
    required super.x,
    required super.y,
    super.width = 196.0,
    super.height = 196.0,
    super.rotation = 0.0,
    super.zIndex = 0,
    super.groupId,
    super.locked = false,
    super.opacity = 1.0,
    required super.createdAtMs,
    required super.updatedAtMs,
    super.rev = 1,
    this.text = '',
    this.colorValue = 0xFFFFF3A3,
    this.textColorValue = 0xFF1C1C1E,
    this.fontSize = 16.0,
    this.bold = false,
    this.textAlign = TextAlignMode.center,
  }) : super(kind: BoardItemKind.stickyNote);

  final String text;
  final int colorValue;
  final int textColorValue;
  final double fontSize;
  final bool bold;
  final TextAlignMode textAlign;

  StickyNoteItem copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? createdAtMs,
    int? updatedAtMs,
    int? rev,
    String? text,
    int? colorValue,
    int? textColorValue,
    double? fontSize,
    bool? bold,
    TextAlignMode? textAlign,
  }) {
    return StickyNoteItem(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: (width ?? this.width).clamp(64.0, 2400.0),
      height: (height ?? this.height).clamp(64.0, 2400.0),
      rotation: rotation ?? this.rotation,
      zIndex: zIndex ?? this.zIndex,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      locked: locked ?? this.locked,
      opacity: (opacity ?? this.opacity).clamp(0.1, 1.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rev: rev ?? this.rev,
      text: text ?? this.text,
      colorValue: colorValue ?? this.colorValue,
      textColorValue: textColorValue ?? this.textColorValue,
      fontSize: (fontSize ?? this.fontSize).clamp(10.0, 96.0),
      bold: bold ?? this.bold,
      textAlign: textAlign ?? this.textAlign,
    );
  }

  @override
  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  }) =>
      copyWith(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        zIndex: zIndex,
        groupId: groupId,
        clearGroup: clearGroup,
        locked: locked,
        opacity: opacity,
        updatedAtMs: updatedAtMs,
        rev: rev,
      );

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'text': text,
        'color': colorValue,
        'textColor': textColorValue,
        'fontSize': _r2(fontSize),
        if (bold) 'bold': true,
        'align': textAlign.name,
      };

  factory StickyNoteItem.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return StickyNoteItem(
      id: (json['id'] as String?) ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: ((json['w'] as num?)?.toDouble() ?? 196.0).clamp(64.0, 2400.0),
      height: ((json['h'] as num?)?.toDouble() ?? 196.0).clamp(64.0, 2400.0),
      rotation: (json['rot'] as num?)?.toDouble() ?? 0.0,
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      groupId: json['gid'] as String?,
      locked: (json['locked'] as bool?) ?? false,
      opacity: ((json['op'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      text: (json['text'] as String?) ?? '',
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFFFFF3A3,
      textColorValue: (json['textColor'] as num?)?.toInt() ?? 0xFF1C1C1E,
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 16.0).clamp(10.0, 96.0),
      bold: (json['bold'] as bool?) ?? false,
      textAlign: TextAlignMode.fromName(json['align'] as String?),
    );
  }
}

final class TextItem extends BoardItem {
  const TextItem({
    required super.id,
    required super.x,
    required super.y,
    super.width = 220.0,
    super.height = 48.0,
    super.rotation = 0.0,
    super.zIndex = 0,
    super.groupId,
    super.locked = false,
    super.opacity = 1.0,
    required super.createdAtMs,
    required super.updatedAtMs,
    super.rev = 1,
    this.text = '',
    this.colorValue = 0xFF1C1C1E,
    this.backgroundColorValue,
    this.fontSize = 18.0,
    this.bold = false,
    this.italic = false,
    this.textAlign = TextAlignMode.left,
    this.autoWidth = false,
  }) : super(kind: BoardItemKind.text);

  final String text;
  final int colorValue;
  final int? backgroundColorValue;
  final double fontSize;
  final bool bold;
  final bool italic;
  final TextAlignMode textAlign;
  final bool autoWidth;

  TextItem copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? createdAtMs,
    int? updatedAtMs,
    int? rev,
    String? text,
    int? colorValue,
    int? backgroundColorValue,
    bool clearBackground = false,
    double? fontSize,
    bool? bold,
    bool? italic,
    TextAlignMode? textAlign,
    bool? autoWidth,
  }) {
    return TextItem(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: (width ?? this.width).clamp(48.0, 4000.0),
      height: (height ?? this.height).clamp(28.0, 4000.0),
      rotation: rotation ?? this.rotation,
      zIndex: zIndex ?? this.zIndex,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      locked: locked ?? this.locked,
      opacity: (opacity ?? this.opacity).clamp(0.1, 1.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rev: rev ?? this.rev,
      text: text ?? this.text,
      colorValue: colorValue ?? this.colorValue,
      backgroundColorValue: clearBackground
          ? null
          : (backgroundColorValue ?? this.backgroundColorValue),
      fontSize: (fontSize ?? this.fontSize).clamp(10.0, 128.0),
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      textAlign: textAlign ?? this.textAlign,
      autoWidth: autoWidth ?? this.autoWidth,
    );
  }

  @override
  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  }) =>
      copyWith(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        zIndex: zIndex,
        groupId: groupId,
        clearGroup: clearGroup,
        locked: locked,
        opacity: opacity,
        updatedAtMs: updatedAtMs,
        rev: rev,
      );

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'text': text,
        'color': colorValue,
        if (backgroundColorValue != null) 'bg': backgroundColorValue,
        'fontSize': _r2(fontSize),
        if (bold) 'bold': true,
        if (italic) 'italic': true,
        'align': textAlign.name,
        if (autoWidth) 'autoW': true,
      };

  factory TextItem.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return TextItem(
      id: (json['id'] as String?) ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: ((json['w'] as num?)?.toDouble() ?? 220.0).clamp(48.0, 4000.0),
      height: ((json['h'] as num?)?.toDouble() ?? 48.0).clamp(28.0, 4000.0),
      rotation: (json['rot'] as num?)?.toDouble() ?? 0.0,
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      groupId: json['gid'] as String?,
      locked: (json['locked'] as bool?) ?? false,
      opacity: ((json['op'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      text: (json['text'] as String?) ?? '',
      colorValue: (json['color'] as num?)?.toInt() ?? 0xFF1C1C1E,
      backgroundColorValue: (json['bg'] as num?)?.toInt(),
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 18.0).clamp(10.0, 128.0),
      bold: (json['bold'] as bool?) ?? false,
      italic: (json['italic'] as bool?) ?? false,
      textAlign: TextAlignMode.fromName(json['align'] as String?),
      autoWidth: (json['autoW'] as bool?) ?? false,
    );
  }
}

final class ShapeItem extends BoardItem {
  const ShapeItem({
    required super.id,
    required super.x,
    required super.y,
    super.width = 160.0,
    super.height = 110.0,
    super.rotation = 0.0,
    super.zIndex = 0,
    super.groupId,
    super.locked = false,
    super.opacity = 1.0,
    required super.createdAtMs,
    required super.updatedAtMs,
    super.rev = 1,
    this.shapeKind = ShapeKind.roundedRect,
    this.fillColorValue = 0x220A84FF,
    this.strokeColorValue = 0xFF0A84FF,
    this.strokeWidth = 2.4,
    this.text = '',
    this.textColorValue = 0xFF1C1C1E,
    this.fontSize = 15.0,
    this.bold = false,
    this.textAlign = TextAlignMode.center,
    this.cornerRadius = 16.0,
  }) : super(kind: BoardItemKind.shape);

  final ShapeKind shapeKind;
  final int fillColorValue;
  final int strokeColorValue;
  final double strokeWidth;
  final String text;
  final int textColorValue;
  final double fontSize;
  final bool bold;
  final TextAlignMode textAlign;
  final double cornerRadius;

  ShapeItem copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? createdAtMs,
    int? updatedAtMs,
    int? rev,
    ShapeKind? shapeKind,
    int? fillColorValue,
    int? strokeColorValue,
    double? strokeWidth,
    String? text,
    int? textColorValue,
    double? fontSize,
    bool? bold,
    TextAlignMode? textAlign,
    double? cornerRadius,
  }) {
    return ShapeItem(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: (width ?? this.width).clamp(24.0, 4000.0),
      height: (height ?? this.height).clamp(24.0, 4000.0),
      rotation: rotation ?? this.rotation,
      zIndex: zIndex ?? this.zIndex,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      locked: locked ?? this.locked,
      opacity: (opacity ?? this.opacity).clamp(0.1, 1.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rev: rev ?? this.rev,
      shapeKind: shapeKind ?? this.shapeKind,
      fillColorValue: fillColorValue ?? this.fillColorValue,
      strokeColorValue: strokeColorValue ?? this.strokeColorValue,
      strokeWidth: (strokeWidth ?? this.strokeWidth).clamp(0.0, 32.0),
      text: text ?? this.text,
      textColorValue: textColorValue ?? this.textColorValue,
      fontSize: (fontSize ?? this.fontSize).clamp(10.0, 96.0),
      bold: bold ?? this.bold,
      textAlign: textAlign ?? this.textAlign,
      cornerRadius: (cornerRadius ?? this.cornerRadius).clamp(0.0, 120.0),
    );
  }

  @override
  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  }) =>
      copyWith(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        zIndex: zIndex,
        groupId: groupId,
        clearGroup: clearGroup,
        locked: locked,
        opacity: opacity,
        updatedAtMs: updatedAtMs,
        rev: rev,
      );

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'shape': shapeKind.name,
        'fill': fillColorValue,
        'stroke': strokeColorValue,
        'strokeW': _r2(strokeWidth),
        if (text.isNotEmpty) 'text': text,
        'textColor': textColorValue,
        'fontSize': _r2(fontSize),
        if (bold) 'bold': true,
        'align': textAlign.name,
        'radius': _r2(cornerRadius),
      };

  factory ShapeItem.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ShapeItem(
      id: (json['id'] as String?) ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: ((json['w'] as num?)?.toDouble() ?? 160.0).clamp(24.0, 4000.0),
      height: ((json['h'] as num?)?.toDouble() ?? 110.0).clamp(24.0, 4000.0),
      rotation: (json['rot'] as num?)?.toDouble() ?? 0.0,
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      groupId: json['gid'] as String?,
      locked: (json['locked'] as bool?) ?? false,
      opacity: ((json['op'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      shapeKind: ShapeKind.fromName(json['shape'] as String?),
      fillColorValue: (json['fill'] as num?)?.toInt() ?? 0x220A84FF,
      strokeColorValue: (json['stroke'] as num?)?.toInt() ?? 0xFF0A84FF,
      strokeWidth: ((json['strokeW'] as num?)?.toDouble() ?? 2.4).clamp(0.0, 32.0),
      text: (json['text'] as String?) ?? '',
      textColorValue: (json['textColor'] as num?)?.toInt() ?? 0xFF1C1C1E,
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 15.0).clamp(10.0, 96.0),
      bold: (json['bold'] as bool?) ?? false,
      textAlign: TextAlignMode.fromName(json['align'] as String?),
      cornerRadius: ((json['radius'] as num?)?.toDouble() ?? 16.0).clamp(0.0, 120.0),
    );
  }
}

final class ConnectorItem extends BoardItem {
  const ConnectorItem({
    required super.id,
    required this.startX,
    required this.startY,
    required this.endX,
    required this.endY,
    super.zIndex = 0,
    super.groupId,
    super.locked = false,
    super.opacity = 1.0,
    required super.createdAtMs,
    required super.updatedAtMs,
    super.rev = 1,
    this.startItemId,
    this.startAnchor,
    this.endItemId,
    this.endAnchor,
    this.style = ConnectorStyle.straight,
    this.startCap = ConnectorEndpointStyle.none,
    this.endCap = ConnectorEndpointStyle.arrow,
    this.strokeColorValue = 0xFF1C1C1E,
    this.strokeWidth = 2.6,
    this.label = '',
  }) : super(
          kind: BoardItemKind.connector,
          x: startX < endX ? startX : endX,
          y: startY < endY ? startY : endY,
          width: (endX - startX) < 0 ? (startX - endX) : (endX - startX),
          height: (endY - startY) < 0 ? (startY - endY) : (endY - startY),
          rotation: 0.0,
        );

  final double startX;
  final double startY;
  final double endX;
  final double endY;
  final String? startItemId;
  final AnchorSide? startAnchor;
  final String? endItemId;
  final AnchorSide? endAnchor;
  final ConnectorStyle style;
  final ConnectorEndpointStyle startCap;
  final ConnectorEndpointStyle endCap;
  final int strokeColorValue;
  final double strokeWidth;
  final String label;

  ui.Offset get start => ui.Offset(startX, startY);
  ui.Offset get end => ui.Offset(endX, endY);

  ui.Offset get midpoint {
    final pts = resolvedControlPoints();
    if (style == ConnectorStyle.curved && pts.length == 4) {
      // Cubic Bézier at t=0.5.
      final p0 = pts[0];
      final p1 = pts[1];
      final p2 = pts[2];
      final p3 = pts[3];
      return ui.Offset(
        0.125 * p0.dx + 0.375 * p1.dx + 0.375 * p2.dx + 0.125 * p3.dx,
        0.125 * p0.dy + 0.375 * p1.dy + 0.375 * p2.dy + 0.125 * p3.dy,
      );
    }
    if (style == ConnectorStyle.elbow && pts.length >= 4) {
      return (pts[1] + pts[2]) * 0.5;
    }
    return (start + end) * 0.5;
  }

  /// Resolves drawing control points: 2 (straight) or 4 (elbow polyline / cubic curve).
  List<ui.Offset> resolvedControlPoints() {
    final s = start;
    final e = end;
    if (style == ConnectorStyle.straight) {
      return [s, e];
    }
    final dx = e.dx - s.dx;
    final dy = e.dy - s.dy;
    final horiz = dx.abs() >= dy.abs();
    if (style == ConnectorStyle.elbow) {
      if (horiz) {
        final midX = s.dx + dx * 0.5;
        return [s, ui.Offset(midX, s.dy), ui.Offset(midX, e.dy), e];
      }
      final midY = s.dy + dy * 0.5;
      return [s, ui.Offset(s.dx, midY), ui.Offset(e.dx, midY), e];
    }
    // Curved cubic Bézier.
    final pull = math.max(36.0, math.min(180.0, (horiz ? dx.abs() : dy.abs()) * 0.5));
    if (horiz) {
      final dir = dx >= 0 ? 1.0 : -1.0;
      return [s, ui.Offset(s.dx + pull * dir, s.dy), ui.Offset(e.dx - pull * dir, e.dy), e];
    }
    final dir = dy >= 0 ? 1.0 : -1.0;
    return [s, ui.Offset(s.dx, s.dy + pull * dir), ui.Offset(e.dx, e.dy - pull * dir), e];
  }

  @override
  ui.Rect get bounds {
    final pts = resolvedControlPoints();
    var minX = pts.first.dx;
    var minY = pts.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i];
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }
    final pad = math.max(12.0, strokeWidth * 3.0);
    return ui.Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  @override
  bool containsWorldPoint(ui.Offset worldPoint, {double tolerance = 10.0}) {
    final hit = math.max(tolerance, strokeWidth * 2.5 + 6.0);
    if (!bounds.inflate(hit).contains(worldPoint)) return false;
    final pts = resolvedControlPoints();
    if (style == ConnectorStyle.straight) {
      return _distToSegment(worldPoint, pts[0], pts[1]) <= hit;
    }
    if (style == ConnectorStyle.elbow) {
      for (var i = 0; i < pts.length - 1; i++) {
        if (_distToSegment(worldPoint, pts[i], pts[i + 1]) <= hit) return true;
      }
      return false;
    }
    // Sample cubic Bézier into 16 segments for accurate hit detection.
    var prev = pts[0];
    for (var i = 1; i <= 16; i++) {
      final t = i / 16.0;
      final mt = 1.0 - t;
      final curr = ui.Offset(
        mt * mt * mt * pts[0].dx +
            3 * mt * mt * t * pts[1].dx +
            3 * mt * t * t * pts[2].dx +
            t * t * t * pts[3].dx,
        mt * mt * mt * pts[0].dy +
            3 * mt * mt * t * pts[1].dy +
            3 * mt * t * t * pts[2].dy +
            t * t * t * pts[3].dy,
      );
      if (_distToSegment(worldPoint, prev, curr) <= hit) return true;
      prev = curr;
    }
    return false;
  }

  ConnectorItem copyWith({
    String? id,
    double? startX,
    double? startY,
    double? endX,
    double? endY,
    String? startItemId,
    bool clearStartBinding = false,
    AnchorSide? startAnchor,
    String? endItemId,
    bool clearEndBinding = false,
    AnchorSide? endAnchor,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? createdAtMs,
    int? updatedAtMs,
    int? rev,
    ConnectorStyle? style,
    ConnectorEndpointStyle? startCap,
    ConnectorEndpointStyle? endCap,
    int? strokeColorValue,
    double? strokeWidth,
    String? label,
  }) {
    return ConnectorItem(
      id: id ?? this.id,
      startX: startX ?? this.startX,
      startY: startY ?? this.startY,
      endX: endX ?? this.endX,
      endY: endY ?? this.endY,
      startItemId: clearStartBinding ? null : (startItemId ?? this.startItemId),
      startAnchor: clearStartBinding ? null : (startAnchor ?? this.startAnchor),
      endItemId: clearEndBinding ? null : (endItemId ?? this.endItemId),
      endAnchor: clearEndBinding ? null : (endAnchor ?? this.endAnchor),
      zIndex: zIndex ?? this.zIndex,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      locked: locked ?? this.locked,
      opacity: (opacity ?? this.opacity).clamp(0.1, 1.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rev: rev ?? this.rev,
      style: style ?? this.style,
      startCap: startCap ?? this.startCap,
      endCap: endCap ?? this.endCap,
      strokeColorValue: strokeColorValue ?? this.strokeColorValue,
      strokeWidth: (strokeWidth ?? this.strokeWidth).clamp(1.0, 24.0),
      label: label ?? this.label,
    );
  }

  @override
  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  }) {
    final dx = x != null ? x - this.x : 0.0;
    final dy = y != null ? y - this.y : 0.0;
    return copyWith(
      startX: startX + dx,
      startY: startY + dy,
      endX: endX + dx,
      endY: endY + dy,
      zIndex: zIndex,
      groupId: groupId,
      clearGroup: clearGroup,
      locked: locked,
      opacity: opacity,
      updatedAtMs: updatedAtMs,
      rev: rev,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'sx': _r2(startX),
        'sy': _r2(startY),
        'ex': _r2(endX),
        'ey': _r2(endY),
        if (startItemId != null) 'sId': startItemId,
        if (startAnchor != null) 'sAnc': startAnchor!.name,
        if (endItemId != null) 'eId': endItemId,
        if (endAnchor != null) 'eAnc': endAnchor!.name,
        'style': style.name,
        'sCap': startCap.name,
        'eCap': endCap.name,
        'stroke': strokeColorValue,
        'strokeW': _r2(strokeWidth),
        if (label.isNotEmpty) 'label': label,
      };

  factory ConnectorItem.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ConnectorItem(
      id: (json['id'] as String?) ?? '',
      startX: (json['sx'] as num?)?.toDouble() ?? 0.0,
      startY: (json['sy'] as num?)?.toDouble() ?? 0.0,
      endX: (json['ex'] as num?)?.toDouble() ?? 100.0,
      endY: (json['ey'] as num?)?.toDouble() ?? 0.0,
      startItemId: json['sId'] as String?,
      startAnchor: AnchorSide.fromName(json['sAnc'] as String?),
      endItemId: json['eId'] as String?,
      endAnchor: AnchorSide.fromName(json['eAnc'] as String?),
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      groupId: json['gid'] as String?,
      locked: (json['locked'] as bool?) ?? false,
      opacity: ((json['op'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      style: ConnectorStyle.fromName(json['style'] as String?),
      startCap: ConnectorEndpointStyle.fromName(json['sCap'] as String?),
      endCap: json['eCap'] == null
          ? ConnectorEndpointStyle.arrow
          : ConnectorEndpointStyle.fromName(json['eCap'] as String?),
      strokeColorValue: (json['stroke'] as num?)?.toInt() ?? 0xFF1C1C1E,
      strokeWidth: ((json['strokeW'] as num?)?.toDouble() ?? 2.6).clamp(1.0, 24.0),
      label: (json['label'] as String?) ?? '',
    );
  }
}

final class ImageItem extends BoardItem {
  const ImageItem({
    required super.id,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    super.rotation = 0.0,
    super.zIndex = 0,
    super.groupId,
    super.locked = false,
    super.opacity = 1.0,
    required super.createdAtMs,
    required super.updatedAtMs,
    super.rev = 1,
    required this.assetHash,
    required this.relativePath,
    required this.originalWidth,
    required this.originalHeight,
    this.cornerRadius = 12.0,
    this.borderColorValue,
    this.shadow = true,
  }) : super(kind: BoardItemKind.image);

  final String assetHash;
  final String relativePath;
  final double originalWidth;
  final double originalHeight;
  final double cornerRadius;
  final int? borderColorValue;
  final bool shadow;

  ImageItem copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? createdAtMs,
    int? updatedAtMs,
    int? rev,
    String? assetHash,
    String? relativePath,
    double? originalWidth,
    double? originalHeight,
    double? cornerRadius,
    int? borderColorValue,
    bool clearBorder = false,
    bool? shadow,
  }) {
    return ImageItem(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: (width ?? this.width).clamp(32.0, 6000.0),
      height: (height ?? this.height).clamp(32.0, 6000.0),
      rotation: rotation ?? this.rotation,
      zIndex: zIndex ?? this.zIndex,
      groupId: clearGroup ? null : (groupId ?? this.groupId),
      locked: locked ?? this.locked,
      opacity: (opacity ?? this.opacity).clamp(0.1, 1.0),
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rev: rev ?? this.rev,
      assetHash: assetHash ?? this.assetHash,
      relativePath: relativePath ?? this.relativePath,
      originalWidth: originalWidth ?? this.originalWidth,
      originalHeight: originalHeight ?? this.originalHeight,
      cornerRadius: (cornerRadius ?? this.cornerRadius).clamp(0.0, 160.0),
      borderColorValue:
          clearBorder ? null : (borderColorValue ?? this.borderColorValue),
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  BoardItem copyWithBase({
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    String? groupId,
    bool clearGroup = false,
    bool? locked,
    double? opacity,
    int? updatedAtMs,
    int? rev,
  }) =>
      copyWith(
        x: x,
        y: y,
        width: width,
        height: height,
        rotation: rotation,
        zIndex: zIndex,
        groupId: groupId,
        clearGroup: clearGroup,
        locked: locked,
        opacity: opacity,
        updatedAtMs: updatedAtMs,
        rev: rev,
      );

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'hash': assetHash,
        'path': relativePath,
        'ow': _r2(originalWidth),
        'oh': _r2(originalHeight),
        'radius': _r2(cornerRadius),
        if (borderColorValue != null) 'border': borderColorValue,
        'shadow': shadow,
      };

  factory ImageItem.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final ow = (json['ow'] as num?)?.toDouble() ?? 320.0;
    final oh = (json['oh'] as num?)?.toDouble() ?? 240.0;
    return ImageItem(
      id: (json['id'] as String?) ?? '',
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: ((json['w'] as num?)?.toDouble() ?? ow).clamp(32.0, 6000.0),
      height: ((json['h'] as num?)?.toDouble() ?? oh).clamp(32.0, 6000.0),
      rotation: (json['rot'] as num?)?.toDouble() ?? 0.0,
      zIndex: (json['z'] as num?)?.toInt() ?? 0,
      groupId: json['gid'] as String?,
      locked: (json['locked'] as bool?) ?? false,
      opacity: ((json['op'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      createdAtMs: (json['createdAt'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAt'] as num?)?.toInt() ?? now,
      rev: (json['rev'] as num?)?.toInt() ?? 1,
      assetHash: (json['hash'] as String?) ?? '',
      relativePath: (json['path'] as String?) ?? '',
      originalWidth: ow,
      originalHeight: oh,
      cornerRadius: ((json['radius'] as num?)?.toDouble() ?? 12.0).clamp(0.0, 160.0),
      borderColorValue: (json['border'] as num?)?.toInt(),
      shadow: (json['shadow'] as bool?) ?? true,
    );
  }
}
