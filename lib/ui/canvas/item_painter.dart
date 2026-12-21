import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../models/board_item.dart';
import '../../storage/board_repository.dart';
import '../../storage/image_cache_manager.dart';
import '../theme/board_theme.dart';

/// Bounded LRU cache of laid-out [TextPainter] instances so scrolling/zooming
/// boards with hundreds of notes and text labels runs smoothly at 120Hz.
class TextLayoutCache {
  TextLayoutCache({this.maxEntries = 256});

  final int maxEntries;
  final LinkedHashMap<String, TextPainter> _cache =
      LinkedHashMap<String, TextPainter>();

  TextPainter getOrLayout({
    required String key,
    required String text,
    required double maxWidth,
    required TextStyle style,
    required TextAlign textAlign,
  }) {
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
      return existing;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
    )..layout(maxWidth: math.max(8.0, maxWidth));
    _cache[key] = painter;
    while (_cache.length > maxEntries) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey)?.dispose();
    }
    return painter;
  }

  void clear() {
    for (final p in _cache.values) {
      p.dispose();
    }
    _cache.clear();
  }
}

class ItemPainter {
  ItemPainter._();

  static final TextLayoutCache textCache = TextLayoutCache();

  static void paintItem(
    ui.Canvas canvas,
    BoardItem item, {
    required bool darkCanvas,
    required double viewportScale,
    required bool isEditing,
    ImageCacheManager? imageCache,
    BoardRepository? repository,
  }) {
    if (item is ConnectorItem) {
      _paintConnector(canvas, item, darkCanvas: darkCanvas, viewportScale: viewportScale, isEditing: isEditing);
      return;
    }

    canvas.save();
    final c = item.center;
    if (item.rotation.abs() > 1e-5) {
      canvas.translate(c.dx, c.dy);
      canvas.rotate(item.rotation);
      canvas.translate(-c.dx, -c.dy);
    }

    if (item.opacity < 0.999) {
      canvas.saveLayer(
        item.rect.inflate(24.0),
        ui.Paint()..color = ui.Color.fromRGBO(255, 255, 255, item.opacity),
      );
    }

    switch (item) {
      case StickyNoteItem s:
        _paintStickyNote(canvas, s, darkCanvas: darkCanvas, viewportScale: viewportScale, isEditing: isEditing);
      case TextItem t:
        _paintTextItem(canvas, t, darkCanvas: darkCanvas, viewportScale: viewportScale, isEditing: isEditing);
      case ShapeItem s:
        _paintShapeItem(canvas, s, darkCanvas: darkCanvas, viewportScale: viewportScale, isEditing: isEditing);
      case ImageItem img:
        _paintImageItem(canvas, img, darkCanvas: darkCanvas, imageCache: imageCache, repository: repository);
      case ConnectorItem _:
        break;
    }

    if (item.locked) {
      final badgeCenter = ui.Offset(item.rect.right - 14.0, item.rect.top + 14.0);
      canvas.drawCircle(
        badgeCenter,
        9.0,
        ui.Paint()..color = const ui.Color(0x991C1C1E),
      );
      final lockRect = ui.Rect.fromCenter(center: badgeCenter + const ui.Offset(0, 1.5), width: 7.5, height: 6.0);
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(lockRect, const ui.Radius.circular(1.2)),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
    }

    if (item.opacity < 0.999) {
      canvas.restore();
    }
    canvas.restore();
  }

  static void _paintStickyNote(
    ui.Canvas canvas,
    StickyNoteItem note, {
    required bool darkCanvas,
    required double viewportScale,
    required bool isEditing,
  }) {
    final r = note.rect;
    final rr = ui.RRect.fromRectAndRadius(r, const ui.Radius.circular(10.0));

    // Soft Freeform-style layered elevation shadow.
    canvas.drawRRect(
      rr.shift(const ui.Offset(0, 8)),
      ui.Paint()
        ..color = ui.Color(darkCanvas ? 0x55000000 : 0x1E000000)
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 14),
    );
    canvas.drawRRect(
      rr.shift(const ui.Offset(0, 2)),
      ui.Paint()
        ..color = ui.Color(darkCanvas ? 0x33000000 : 0x12000000)
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 3),
    );

    canvas.drawRRect(rr, ui.Paint()..color = ui.Color(note.colorValue));
    // Subtle top paper fold accent.
    canvas.drawRRect(
      ui.RRect.fromRectAndCorners(
        ui.Rect.fromLTWH(r.left, r.top, r.width, 6.0),
        topLeft: const ui.Radius.circular(10.0),
        topRight: const ui.Radius.circular(10.0),
      ),
      ui.Paint()..color = const ui.Color(0x14000000),
    );
    canvas.drawRRect(
      rr,
      ui.Paint()
        ..color = const ui.Color(0x18000000)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    if (!isEditing) {
      _paintCenteredOrAlignedText(
        canvas,
        cacheKey: 'sticky:${note.id}:${note.rev}:${note.width.round()}:${note.text.hashCode}',
        text: note.text.isEmpty ? '' : note.text,
        box: r.deflate(14.0),
        color: ui.Color(note.textColorValue),
        fontSize: note.fontSize,
        bold: note.bold,
        italic: false,
        align: note.textAlign,
        viewportScale: viewportScale,
        verticalCenter: true,
      );
    }
  }

  static void _paintTextItem(
    ui.Canvas canvas,
    TextItem item, {
    required bool darkCanvas,
    required double viewportScale,
    required bool isEditing,
  }) {
    final r = item.rect;
    if (item.backgroundColorValue != null) {
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(r, const ui.Radius.circular(8.0)),
        ui.Paint()..color = ui.Color(item.backgroundColorValue!),
      );
    }
    if (isEditing) return;
    _paintCenteredOrAlignedText(
      canvas,
      cacheKey: 'text:${item.id}:${item.rev}:${item.width.round()}:${item.text.hashCode}',
      text: item.text,
      box: r.deflate(6.0),
      color: ui.Color(item.colorValue),
      fontSize: item.fontSize,
      bold: item.bold,
      italic: item.italic,
      align: item.textAlign,
      viewportScale: viewportScale,
      verticalCenter: false,
    );
  }

  static ui.Path buildShapePath(ShapeItem shape) {
    final r = shape.rect;
    final path = ui.Path();
    switch (shape.shapeKind) {
      case ShapeKind.rectangle:
        path.addRect(r);
      case ShapeKind.roundedRect:
        path.addRRect(
          ui.RRect.fromRectAndRadius(r, ui.Radius.circular(shape.cornerRadius)),
        );
      case ShapeKind.pill:
        final rad = math.min(r.width, r.height) * 0.5;
        path.addRRect(ui.RRect.fromRectAndRadius(r, ui.Radius.circular(rad)));
      case ShapeKind.ellipse:
        path.addOval(r);
      case ShapeKind.diamond:
        path
          ..moveTo(r.center.dx, r.top)
          ..lineTo(r.right, r.center.dy)
          ..lineTo(r.center.dx, r.bottom)
          ..lineTo(r.left, r.center.dy)
          ..close();
      case ShapeKind.triangle:
        path
          ..moveTo(r.center.dx, r.top)
          ..lineTo(r.right, r.bottom)
          ..lineTo(r.left, r.bottom)
          ..close();
      case ShapeKind.star:
        const points = 5;
        final cx = r.center.dx;
        final cy = r.center.dy;
        final outerRx = r.width * 0.5;
        final outerRy = r.height * 0.5;
        final innerRx = outerRx * 0.44;
        final innerRy = outerRy * 0.44;
        for (var i = 0; i < points * 2; i++) {
          final angle = -math.pi * 0.5 + i * math.pi / points;
          final rx = i.isEven ? outerRx : innerRx;
          final ry = i.isEven ? outerRy : innerRy;
          final px = cx + math.cos(angle) * rx;
          final py = cy + math.sin(angle) * ry;
          if (i == 0) {
            path.moveTo(px, py);
          } else {
            path.lineTo(px, py);
          }
        }
        path.close();
      case ShapeKind.arrowRight:
        final bodyTop = r.top + r.height * 0.24;
        final bodyBottom = r.bottom - r.height * 0.24;
        final headStart = r.left + r.width * 0.58;
        path
          ..moveTo(r.left, bodyTop)
          ..lineTo(headStart, bodyTop)
          ..lineTo(headStart, r.top)
          ..lineTo(r.right, r.center.dy)
          ..lineTo(headStart, r.bottom)
          ..lineTo(headStart, bodyBottom)
          ..lineTo(r.left, bodyBottom)
          ..close();
    }
    return path;
  }

  static void _paintShapeItem(
    ui.Canvas canvas,
    ShapeItem shape, {
    required bool darkCanvas,
    required double viewportScale,
    required bool isEditing,
  }) {
    final path = buildShapePath(shape);
    if ((shape.fillColorValue >> 24) & 0xFF > 0) {
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = ui.Color(shape.fillColorValue)
          ..style = ui.PaintingStyle.fill,
      );
    }
    if (shape.strokeWidth > 0 && (shape.strokeColorValue >> 24) & 0xFF > 0) {
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = ui.Color(shape.strokeColorValue)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = shape.strokeWidth
          ..strokeJoin = ui.StrokeJoin.round,
      );
    }
    if (!isEditing && shape.text.isNotEmpty) {
      _paintCenteredOrAlignedText(
        canvas,
        cacheKey: 'shape:${shape.id}:${shape.rev}:${shape.width.round()}:${shape.text.hashCode}',
        text: shape.text,
        box: shape.rect.deflate(12.0),
        color: ui.Color(shape.textColorValue),
        fontSize: shape.fontSize,
        bold: shape.bold,
        italic: false,
        align: shape.textAlign,
        viewportScale: viewportScale,
        verticalCenter: true,
      );
    }
  }

  static void _paintConnector(
    ui.Canvas canvas,
    ConnectorItem conn, {
    required bool darkCanvas,
    required double viewportScale,
    required bool isEditing,
  }) {
    final pts = conn.resolvedControlPoints();
    final path = ui.Path()..moveTo(pts.first.dx, pts.first.dy);
    if (conn.style == ConnectorStyle.straight) {
      path.lineTo(pts.last.dx, pts.last.dy);
    } else if (conn.style == ConnectorStyle.elbow) {
      for (var i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].dx, pts[i].dy);
      }
    } else {
      path.cubicTo(
        pts[1].dx,
        pts[1].dy,
        pts[2].dx,
        pts[2].dy,
        pts[3].dx,
        pts[3].dy,
      );
    }

    final strokePaint = ui.Paint()
      ..color = ui.Color(conn.strokeColorValue).withValues(alpha: conn.opacity)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = conn.strokeWidth
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    // Endpoint caps.
    final startDir = pts.length >= 2 ? (pts[0] - pts[1]) : const ui.Offset(-1, 0);
    final endDir = pts.length >= 2
        ? (pts.last - pts[pts.length - 2])
        : const ui.Offset(1, 0);
    _paintEndpointCap(
      canvas,
      tip: pts.first,
      direction: startDir,
      style: conn.startCap,
      color: strokePaint.color,
      strokeWidth: conn.strokeWidth,
    );
    _paintEndpointCap(
      canvas,
      tip: pts.last,
      direction: endDir,
      style: conn.endCap,
      color: strokePaint.color,
      strokeWidth: conn.strokeWidth,
    );

    if (!isEditing && conn.label.isNotEmpty && conn.strokeWidth * viewportScale > 0.6) {
      final mid = conn.midpoint;
      final style = TextStyle(
        color: BoardTheme.chromeInk(darkCanvas),
        fontSize: 13.0,
        fontWeight: FontWeight.w500,
      );
      final tp = textCache.getOrLayout(
        key: 'conn:${conn.id}:${conn.rev}:${conn.label.hashCode}',
        text: conn.label,
        maxWidth: 180.0,
        style: style,
        textAlign: TextAlign.center,
      );
      final pill = ui.Rect.fromCenter(
        center: mid,
        width: tp.width + 16.0,
        height: tp.height + 8.0,
      );
      final rr = ui.RRect.fromRectAndRadius(pill, const ui.Radius.circular(10.0));
      canvas.drawRRect(rr, ui.Paint()..color = BoardTheme.canvasBg(darkCanvas));
      canvas.drawRRect(
        rr,
        ui.Paint()
          ..color = ui.Color(conn.strokeColorValue).withValues(alpha: 0.35)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      tp.paint(canvas, ui.Offset(mid.dx - tp.width * 0.5, mid.dy - tp.height * 0.5));
    }
  }

  static void _paintEndpointCap(
    ui.Canvas canvas, {
    required ui.Offset tip,
    required ui.Offset direction,
    required ConnectorEndpointStyle style,
    required ui.Color color,
    required double strokeWidth,
  }) {
    if (style == ConnectorEndpointStyle.none) return;
    final len = direction.distance;
    if (len < 1e-4) return;
    final dir = direction / len;
    if (style == ConnectorEndpointStyle.dot) {
      canvas.drawCircle(tip, math.max(4.0, strokeWidth * 1.9), ui.Paint()..color = color);
      return;
    }
    final n = ui.Offset(-dir.dy, dir.dx);
    final headLen = math.max(11.0, strokeWidth * 4.5);
    final headW = math.max(5.5, strokeWidth * 2.2);
    final left = tip - dir * headLen + n * headW;
    final right = tip - dir * headLen - n * headW;
    final arrow = ui.Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();
    canvas.drawPath(arrow, ui.Paint()..color = color);
  }

  static void _paintImageItem(
    ui.Canvas canvas,
    ImageItem img, {
    required bool darkCanvas,
    ImageCacheManager? imageCache,
    BoardRepository? repository,
  }) {
    final r = img.rect;
    final rr = ui.RRect.fromRectAndRadius(r, ui.Radius.circular(img.cornerRadius));
    if (img.shadow) {
      canvas.drawRRect(
        rr.shift(const ui.Offset(0, 6)),
        ui.Paint()
          ..color = ui.Color(darkCanvas ? 0x55000000 : 0x1A000000)
          ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 12),
      );
    }

    final key = img.relativePath.isNotEmpty ? img.relativePath : img.assetHash;
    final loaded = imageCache?.getLoaded(key);
    if (loaded != null) {
      canvas.save();
      canvas.clipRRect(rr);
      final src = ui.Rect.fromLTWH(
        0,
        0,
        loaded.width.toDouble(),
        loaded.height.toDouble(),
      );
      canvas.drawImageRect(loaded, src, r, ui.Paint()..filterQuality = ui.FilterQuality.medium);
      canvas.restore();
    } else {
      if (imageCache != null && repository != null && img.relativePath.isNotEmpty) {
        imageCache.requestLoad(key, () => repository.loadImageAsset(img.relativePath));
      }
      canvas.drawRRect(
        rr,
        ui.Paint()..color = darkCanvas ? const ui.Color(0xFF23262E) : const ui.Color(0xFFE7EAEF),
      );
      final iconPaint = ui.Paint()
        ..color = darkCanvas ? const ui.Color(0xFF555966) : const ui.Color(0xFFB5BAC5)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 2.0;
      canvas.drawRect(
        ui.Rect.fromCenter(center: r.center, width: math.min(48, r.width * 0.4), height: math.min(36, r.height * 0.4)),
        iconPaint,
      );
    }

    if (img.borderColorValue != null) {
      canvas.drawRRect(
        rr,
        ui.Paint()
          ..color = ui.Color(img.borderColorValue!)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
  }

  static void _paintCenteredOrAlignedText(
    ui.Canvas canvas, {
    required String cacheKey,
    required String text,
    required ui.Rect box,
    required ui.Color color,
    required double fontSize,
    required bool bold,
    required bool italic,
    required TextAlignMode align,
    required double viewportScale,
    required bool verticalCenter,
  }) {
    if (text.isEmpty) return;
    // LOD downgrade when zoomed far out to preserve 120Hz scrolling.
    if (fontSize * viewportScale < 3.0) {
      final linePaint = ui.Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = math.max(1.5, fontSize * 0.55)
        ..strokeCap = ui.StrokeCap.round;
      final y = box.center.dy;
      canvas.drawLine(
        ui.Offset(box.left + 8, y),
        ui.Offset(box.right - 8, y),
        linePaint,
      );
      return;
    }

    final tp = textCache.getOrLayout(
      key: cacheKey,
      text: text,
      maxWidth: box.width,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        height: 1.32,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      ),
      textAlign: align.toUiTextAlign(),
    );
    final dx = switch (align) {
      TextAlignMode.left => box.left,
      TextAlignMode.center => box.left + (box.width - tp.width) * 0.5,
      TextAlignMode.right => box.right - tp.width,
    };
    final dy = verticalCenter
        ? box.top + math.max(0.0, (box.height - tp.height) * 0.5)
        : box.top;
    canvas.save();
    canvas.clipRect(box.inflate(2.0));
    tp.paint(canvas, ui.Offset(dx, dy));
    canvas.restore();
  }
}
