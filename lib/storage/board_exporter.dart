import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../engine/hit_test.dart';
import '../engine/ink_engine.dart';
import '../models/board.dart';
import '../models/board_item.dart';
import '../models/stroke.dart';
import '../ui/canvas/canvas_painters.dart';
import '../ui/canvas/item_painter.dart';
import '../ui/theme/board_theme.dart';
import 'board_repository.dart';
import 'image_cache_manager.dart';

class BoardExporter {
  const BoardExporter._();

  static const double _exportPadding = 48.0;
  static const double _maxPngDimension = 4096.0;
  static const double _defaultPngScale = 2.0;

  static ui.Rect _computeExportWorldRect(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
  }) {
    ui.Rect? bounds = computeAllStrokesBounds(doc.strokes);
    for (final item in doc.items) {
      final b = item.bounds;
      if (b.isEmpty) continue;
      bounds = bounds == null ? b : bounds.expandToInclude(b);
    }
    if (bounds != null && !bounds.isEmpty) {
      return bounds.inflate(_exportPadding);
    }
    final size = fallbackViewportSize ?? const ui.Size(1024, 768);
    final w = math.max(320.0, size.width);
    final h = math.max(240.0, size.height);
    return ui.Rect.fromLTWH(0, 0, w, h);
  }

  /// Renders the board to PNG bytes at up to 2x DPI, clamped strictly to 4096px max edge.
  static Future<Uint8List> renderPngBytes(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
    ImageCacheManager? imageCache,
    BoardRepository? repository,
  }) async {
    final worldRect = _computeExportWorldRect(
      doc,
      fallbackViewportSize: fallbackViewportSize,
    );
    final maxSide = math.max(worldRect.width, worldRect.height);
    final scale = math.min(_defaultPngScale, _maxPngDimension / math.max(1.0, maxSide));
    final pixelW = math.max(1, (worldRect.width * scale).ceil());
    final pixelH = math.max(1, (worldRect.height * scale).ceil());

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
    );

    final pan = ui.Offset(-worldRect.left * scale, -worldRect.top * scale);
    paintPaperBackground(
      canvas,
      ui.Size(pixelW.toDouble(), pixelH.toDouble()),
      style: doc.paperStyle,
      darkCanvas: doc.darkCanvas,
      pan: pan,
      scale: scale,
    );

    canvas.save();
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(scale, scale);

    final entries = <({int z, int order, Stroke? stroke, BoardItem? item})>[];
    var seq = 0;
    for (final item in doc.items) {
      entries.add((z: item.zIndex, order: seq++, stroke: null, item: item));
    }
    for (final stroke in doc.strokes) {
      entries.add((z: stroke.zIndex, order: seq++, stroke: stroke, item: null));
    }
    entries.sort((a, b) {
      final cmp = a.z.compareTo(b.z);
      return cmp != 0 ? cmp : a.order.compareTo(b.order);
    });
    for (final entry in entries) {
      if (entry.item != null) {
        ItemPainter.paintItem(
          canvas,
          entry.item!,
          darkCanvas: doc.darkCanvas,
          viewportScale: scale,
          isEditing: false,
          imageCache: imageCache,
          repository: repository,
        );
      } else {
        final s = entry.stroke!;
        final paint = InkEngine.buildPaint(s, darkCanvas: doc.darkCanvas);
        canvas.drawPath(s.outlinePath, paint);
      }
    }
    canvas.restore();

    final picture = recorder.endRecording();
    final image = await picture.toImage(pixelW, pixelH);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('Failed to encode PNG bytes');
      }
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  /// Exports lossless vector SVG matching the exact midpoint-Bézier ink outlines.
  static String exportSvgString(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
  }) {
    final worldRect = _computeExportWorldRect(
      doc,
      fallbackViewportSize: fallbackViewportSize,
    );
    final w = worldRect.width.toStringAsFixed(2);
    final h = worldRect.height.toStringAsFixed(2);
    final bgHex = _hexRgb(BoardTheme.canvasBg(doc.darkCanvas).toARGB32());
    final gridHex = _hexRgb(BoardTheme.gridColor(doc.darkCanvas).toARGB32());

    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'viewBox="0 0 $w $h" width="$w" height="$h">',
      )
      ..writeln('  <title>${_escapeXml(doc.title)}</title>')
      ..writeln('  <rect width="100%" height="100%" fill="$bgHex"/>');

    if (doc.paperStyle != PaperStyle.blank) {
      _writeSvgPaperPattern(buf, doc.paperStyle, gridHex);
    }

    final tx = (-worldRect.left).toStringAsFixed(2);
    final ty = (-worldRect.top).toStringAsFixed(2);
    buf.writeln('  <g transform="translate($tx,$ty)">');
    for (final item in doc.items) {
      _writeSvgItem(buf, item, doc.darkCanvas);
    }
    for (final stroke in doc.strokes) {
      final d = stroke.outline.toSvgPathData();
      if (d.isEmpty) continue;
      final fillHex = _hexRgb(stroke.colorValue);
      final alpha = InkEngine.effectiveOpacity(stroke).toStringAsFixed(3);
      final blendStyle =
          stroke.tool == PenTool.highlighter && !doc.darkCanvas
              ? ' style="mix-blend-mode:multiply"'
              : '';
      buf.writeln(
        '    <path d="$d" fill="$fillHex" fill-opacity="$alpha"$blendStyle/>',
      );
    }
    buf
      ..writeln('  </g>')
      ..writeln('</svg>');
    return buf.toString();
  }

  static void _writeSvgItem(StringBuffer buf, BoardItem item, bool darkCanvas) {
    final rotDeg = (item.rotation * 180.0 / math.pi).toStringAsFixed(2);
    final cx = item.center.dx.toStringAsFixed(2);
    final cy = item.center.dy.toStringAsFixed(2);
    final openRot = item.rotation.abs() > 1e-4
        ? '<g transform="rotate($rotDeg $cx $cy)">'
        : '<g>';
    switch (item) {
      case StickyNoteItem s:
        buf
          ..writeln('    $openRot')
          ..writeln(
            '      <rect x="${s.x.toStringAsFixed(2)}" y="${s.y.toStringAsFixed(2)}" '
            'width="${s.width.toStringAsFixed(2)}" height="${s.height.toStringAsFixed(2)}" '
            'rx="10" fill="${_hexRgb(s.colorValue)}"/>',
          );
        if (s.text.isNotEmpty) {
          buf.writeln(
            '      <text x="$cx" y="$cy" fill="${_hexRgb(s.textColorValue)}" '
            'font-size="${s.fontSize.toStringAsFixed(1)}" text-anchor="middle" '
            'dominant-baseline="central">${_escapeXml(s.text)}</text>',
          );
        }
        buf.writeln('    </g>');
      case TextItem t:
        buf.writeln('    $openRot');
        if (t.backgroundColorValue != null) {
          buf.writeln(
            '      <rect x="${t.x.toStringAsFixed(2)}" y="${t.y.toStringAsFixed(2)}" '
            'width="${t.width.toStringAsFixed(2)}" height="${t.height.toStringAsFixed(2)}" '
            'rx="8" fill="${_hexRgb(t.backgroundColorValue!)}"/>',
          );
        }
        if (t.text.isNotEmpty) {
          buf.writeln(
            '      <text x="${(t.x + 6).toStringAsFixed(2)}" '
            'y="${(t.y + t.fontSize + 4).toStringAsFixed(2)}" '
            'fill="${_hexRgb(t.colorValue)}" '
            'font-size="${t.fontSize.toStringAsFixed(1)}">${_escapeXml(t.text)}</text>',
          );
        }
        buf.writeln('    </g>');
      case ShapeItem s:
        final strokeHex = _hexRgb(s.strokeColorValue);
        final fillHex = _hexRgb(s.fillColorValue);
        final fillOp = (((s.fillColorValue >> 24) & 0xFF) / 255.0).toStringAsFixed(3);
        buf.writeln('    $openRot');
        if (s.shapeKind == ShapeKind.ellipse) {
          buf.writeln(
            '      <ellipse cx="$cx" cy="$cy" '
            'rx="${(s.width * 0.5).toStringAsFixed(2)}" '
            'ry="${(s.height * 0.5).toStringAsFixed(2)}" '
            'fill="$fillHex" fill-opacity="$fillOp" stroke="$strokeHex" '
            'stroke-width="${s.strokeWidth.toStringAsFixed(2)}"/>',
          );
        } else {
          buf.writeln(
            '      <rect x="${s.x.toStringAsFixed(2)}" y="${s.y.toStringAsFixed(2)}" '
            'width="${s.width.toStringAsFixed(2)}" height="${s.height.toStringAsFixed(2)}" '
            'rx="${s.cornerRadius.toStringAsFixed(2)}" fill="$fillHex" fill-opacity="$fillOp" '
            'stroke="$strokeHex" stroke-width="${s.strokeWidth.toStringAsFixed(2)}"/>',
          );
        }
        if (s.text.isNotEmpty) {
          buf.writeln(
            '      <text x="$cx" y="$cy" fill="${_hexRgb(s.textColorValue)}" '
            'font-size="${s.fontSize.toStringAsFixed(1)}" text-anchor="middle" '
            'dominant-baseline="central">${_escapeXml(s.text)}</text>',
          );
        }
        buf.writeln('    </g>');
      case ConnectorItem c:
        final pts = c.resolvedControlPoints();
        final d = c.style == ConnectorStyle.curved
            ? 'M ${pts[0].dx.toStringAsFixed(2)} ${pts[0].dy.toStringAsFixed(2)} '
              'C ${pts[1].dx.toStringAsFixed(2)} ${pts[1].dy.toStringAsFixed(2)}, '
              '${pts[2].dx.toStringAsFixed(2)} ${pts[2].dy.toStringAsFixed(2)}, '
              '${pts[3].dx.toStringAsFixed(2)} ${pts[3].dy.toStringAsFixed(2)}'
            : pts
                .asMap()
                .entries
                .map((e) =>
                    '${e.key == 0 ? 'M' : 'L'} ${e.value.dx.toStringAsFixed(2)} ${e.value.dy.toStringAsFixed(2)}')
                .join(' ');
        buf.writeln(
          '    <path d="$d" fill="none" stroke="${_hexRgb(c.strokeColorValue)}" '
          'stroke-width="${c.strokeWidth.toStringAsFixed(2)}" stroke-linecap="round"/>',
        );
      case ImageItem img:
        buf.writeln(
          '    $openRot<rect x="${img.x.toStringAsFixed(2)}" y="${img.y.toStringAsFixed(2)}" '
          'width="${img.width.toStringAsFixed(2)}" height="${img.height.toStringAsFixed(2)}" '
          'rx="${img.cornerRadius.toStringAsFixed(2)}" fill="#e7eaef" stroke="#b5bac5"/></g>',
        );
    }
  }

  static void _writeSvgPaperPattern(
    StringBuffer buf,
    PaperStyle style,
    String gridHex,
  ) {
    buf.writeln('  <defs>');
    switch (style) {
      case PaperStyle.dotGrid:
        buf
          ..writeln(
            '    <pattern id="paper" width="32" height="32" patternUnits="userSpaceOnUse">',
          )
          ..writeln('      <circle cx="16" cy="16" r="1.2" fill="$gridHex"/>')
          ..writeln('    </pattern>');
      case PaperStyle.grid:
        buf
          ..writeln(
            '    <pattern id="paper" width="32" height="32" patternUnits="userSpaceOnUse">',
          )
          ..writeln(
            '      <path d="M 32 0 L 0 0 0 32" fill="none" stroke="$gridHex" stroke-width="0.8"/>',
          )
          ..writeln('    </pattern>');
      case PaperStyle.ruled:
        buf
          ..writeln(
            '    <pattern id="paper" width="40" height="40" patternUnits="userSpaceOnUse">',
          )
          ..writeln(
            '      <line x1="0" y1="39.5" x2="40" y2="39.5" stroke="$gridHex" stroke-width="0.8"/>',
          )
          ..writeln('    </pattern>');
      case PaperStyle.blank:
        break;
    }
    buf
      ..writeln('  </defs>')
      ..writeln('  <rect width="100%" height="100%" fill="url(#paper)"/>');
  }

  /// Exports a crisp vector PDF page sized to the content aspect ratio.
  static Future<Uint8List> exportPdfBytes(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
  }) async {
    final worldRect = _computeExportWorldRect(
      doc,
      fallbackViewportSize: fallbackViewportSize,
    );
    final pageFormat = PdfPageFormat(
      math.max(120.0, worldRect.width),
      math.max(120.0, worldRect.height),
      marginAll: 0,
    );

    final pdf = pw.Document(title: doc.title, creator: '17board');
    final bgColor = _pdfColor(BoardTheme.canvasBg(doc.darkCanvas).toARGB32());

    pdf.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (context) {
          return pw.CustomPaint(
            size: PdfPoint(pageFormat.width, pageFormat.height),
            painter: (PdfGraphics canvas, PdfPoint size) {
              canvas
                ..setFillColor(bgColor)
                ..drawRect(0, 0, size.x, size.y)
                ..fillPath();

              for (final item in doc.items) {
                double py(double wy) => size.y - (wy - worldRect.top);
                double px(double wx) => wx - worldRect.left;
                switch (item) {
                  case StickyNoteItem s:
                    canvas
                      ..setFillColor(_pdfColor(s.colorValue))
                      ..drawRRect(px(s.x), py(s.y + s.height), s.width, s.height, 10, 10)
                      ..fillPath();
                  case ShapeItem s:
                    canvas.saveContext();
                    canvas.setStrokeColor(_pdfColor(s.strokeColorValue));
                    canvas.setLineWidth(math.max(1.0, s.strokeWidth));
                    if (s.shapeKind == ShapeKind.ellipse) {
                      canvas.drawEllipse(
                        px(s.center.dx),
                        py(s.center.dy),
                        s.width * 0.5,
                        s.height * 0.5,
                      );
                    } else {
                      canvas.drawRRect(
                        px(s.x),
                        py(s.y + s.height),
                        s.width,
                        s.height,
                        s.cornerRadius,
                        s.cornerRadius,
                      );
                    }
                    canvas.strokePath();
                    canvas.restoreContext();
                  case ConnectorItem c:
                    canvas.saveContext();
                    canvas
                      ..setStrokeColor(_pdfColor(c.strokeColorValue))
                      ..setLineWidth(math.max(1.0, c.strokeWidth))
                      ..moveTo(px(c.startX), py(c.startY))
                      ..lineTo(px(c.endX), py(c.endY))
                      ..strokePath();
                    canvas.restoreContext();
                  case TextItem _:
                  case ImageItem _:
                    break;
                }
              }

              for (final stroke in doc.strokes) {
                final pts = stroke.outline.outlinePoints;
                if (pts.length < 3) continue;
                final alpha = InkEngine.effectiveOpacity(stroke);
                canvas.saveContext();
                if (alpha < 0.999) {
                  canvas.setGraphicState(
                    PdfGraphicState(fillOpacity: alpha),
                  );
                }
                canvas.setFillColor(_pdfColor(stroke.colorValue));
                _tracePdfMidpointBezier(
                  canvas,
                  pts,
                  offsetX: -worldRect.left,
                  offsetY: -worldRect.top,
                  pageHeight: size.y,
                );
                canvas.fillPath();
                canvas.restoreContext();
              }
            },
          );
        },
      ),
    );
    return pdf.save();
  }

  static void _tracePdfMidpointBezier(
    PdfGraphics canvas,
    List<ui.Offset> pts, {
    required double offsetX,
    required double offsetY,
    required double pageHeight,
  }) {
    double px(double wx) => wx + offsetX;
    double py(double wy) => pageHeight - (wy + offsetY);

    final n = pts.length;
    final startMidX = (pts[n - 1].dx + pts[0].dx) * 0.5;
    final startMidY = (pts[n - 1].dy + pts[0].dy) * 0.5;
    var curX = px(startMidX);
    var curY = py(startMidY);
    canvas.moveTo(curX, curY);

    for (var i = 0; i < n; i++) {
      final ctrl = pts[i];
      final next = pts[(i + 1) % n];
      final endMidX = (ctrl.dx + next.dx) * 0.5;
      final endMidY = (ctrl.dy + next.dy) * 0.5;

      final cx = px(ctrl.dx);
      final cy = py(ctrl.dy);
      final ex = px(endMidX);
      final ey = py(endMidY);

      // Exact degree elevation from quadratic Bézier (cur, ctrl, end) to cubic Bézier.
      final c1x = curX + (2.0 / 3.0) * (cx - curX);
      final c1y = curY + (2.0 / 3.0) * (cy - curY);
      final c2x = ex + (2.0 / 3.0) * (cx - ex);
      final c2y = ey + (2.0 / 3.0) * (cy - ey);
      canvas.curveTo(c1x, c1y, c2x, c2y, ex, ey);
      curX = ex;
      curY = ey;
    }
    canvas.closePath();
  }

  /// Lossless `.17board` JSON string retaining pressure, tilt, theme, and viewport.
  static String exportBoardJsonString(BoardDocument doc) =>
      jsonEncode(doc.toJson());

  static BoardDocument importBoardDocumentFromJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid .17board payload');
    }
    return BoardDocument.fromJson(decoded);
  }

  static Future<String?> pickBoardFileContent() async {
    const group = XTypeGroup(
      label: '17board',
      extensions: ['17board', 'json'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    return file.readAsString();
  }

  static Future<String?> exportAndSharePng(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
    ImageCacheManager? imageCache,
    BoardRepository? repository,
  }) async {
    final bytes = await renderPngBytes(
      doc,
      fallbackViewportSize: fallbackViewportSize,
      imageCache: imageCache,
      repository: repository,
    );
    final baseName = _safeFileName(doc.title);
    return _saveOrShareBytes(
      bytes: bytes,
      suggestedName: '$baseName.png',
      mimeType: 'image/png',
      label: 'PNG',
      extensions: const ['png'],
    );
  }

  static Future<String?> exportAndShareSvg(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
  }) async {
    final svg = exportSvgString(
      doc,
      fallbackViewportSize: fallbackViewportSize,
    );
    final baseName = _safeFileName(doc.title);
    return _saveOrShareBytes(
      bytes: Uint8List.fromList(utf8.encode(svg)),
      suggestedName: '$baseName.svg',
      mimeType: 'image/svg+xml',
      label: 'SVG',
      extensions: const ['svg'],
    );
  }

  static Future<String?> exportAndSharePdf(
    BoardDocument doc, {
    ui.Size? fallbackViewportSize,
  }) async {
    final bytes = await exportPdfBytes(
      doc,
      fallbackViewportSize: fallbackViewportSize,
    );
    final baseName = _safeFileName(doc.title);
    return _saveOrShareBytes(
      bytes: bytes,
      suggestedName: '$baseName.pdf',
      mimeType: 'application/pdf',
      label: 'PDF',
      extensions: const ['pdf'],
    );
  }

  static Future<String?> exportAndShareBoard(BoardDocument doc) async {
    final json = exportBoardJsonString(doc);
    final baseName = _safeFileName(doc.title);
    return _saveOrShareBytes(
      bytes: Uint8List.fromList(utf8.encode(json)),
      suggestedName: '$baseName.17board',
      mimeType: 'application/json',
      label: '17board',
      extensions: const ['17board'],
    );
  }

  static Future<String?> _saveOrShareBytes({
    required Uint8List bytes,
    required String suggestedName,
    required String mimeType,
    required String label,
    required List<String> extensions,
  }) async {
    final isDesktop =
        Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    if (isDesktop) {
      final location = await getSaveLocation(
        suggestedName: suggestedName,
        acceptedTypeGroups: [XTypeGroup(label: label, extensions: extensions)],
      );
      if (location == null) return null;
      final file = File(location.path);
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    }

    final tmpDir = await getTemporaryDirectory();
    final target = File('${tmpDir.path}${Platform.pathSeparator}$suggestedName');
    await target.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(target.path, mimeType: mimeType, name: suggestedName)],
        subject: suggestedName,
      ),
    );
    return target.path;
  }

  static String _safeFileName(String raw) {
    final trimmed = raw.trim();
    final cleaned = trimmed
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return cleaned.isEmpty ? '17board' : cleaned;
  }

  static String _hexRgb(int argb) {
    final rgb = argb & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  static PdfColor _pdfColor(int argb) {
    final r = ((argb >> 16) & 0xFF) / 255.0;
    final g = ((argb >> 8) & 0xFF) / 255.0;
    final b = (argb & 0xFF) / 255.0;
    return PdfColor(r, g, b);
  }

  static String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
