import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/board.dart';
import '../models/board_item.dart';
import '../models/stroke.dart';
import 'content_hash.dart';

class BoardRepository {
  // ignore: prefer_initializing_formals
  BoardRepository({Directory? overrideDir}) : _overrideDir = overrideDir;

  static const Uuid _uuid = Uuid();
  static const String _indexFileName = 'index.json';
  static const String _boardsDirName = 'boards';
  static const String _assetsDirName = 'assets';
  static const int _isolateEncodeThreshold = 150;

  final Directory? _overrideDir;
  Directory? _rootDir;
  Directory? _boardsDir;
  Directory? _assetsDir;

  String? _lastOpenedBoardId;
  String _deviceId = '';
  List<BoardMeta> _cachedMeta = <BoardMeta>[];

  void Function(String boardId)? onBoardSaved;
  void Function(String boardId)? onBoardDeleted;
  Future<Uint8List?> Function(String assetHash, String ext)? remoteAssetLoader;

  Future<void> _ensureReady() async {
    if (_rootDir != null && _boardsDir != null && _assetsDir != null) return;
    final base = _overrideDir ?? await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}17board');
    final boards = Directory('${root.path}${Platform.pathSeparator}$_boardsDirName');
    final assets = Directory('${root.path}${Platform.pathSeparator}$_assetsDirName');
    if (!root.existsSync()) {
      await root.create(recursive: true);
    }
    if (!boards.existsSync()) {
      await boards.create(recursive: true);
    }
    if (!assets.existsSync()) {
      await assets.create(recursive: true);
    }
    _rootDir = root;
    _boardsDir = boards;
    _assetsDir = assets;
    await _loadOrRebuildIndex();
  }

  File get _indexFile =>
      File('${_rootDir!.path}${Platform.pathSeparator}$_indexFileName');

  Future<File> syncStateFile() async {
    await _ensureReady();
    return File('${_rootDir!.path}${Platform.pathSeparator}sync_state.json');
  }

  File _boardFile(String id) {
    final safeId = _sanitizeId(id);
    return File('${_boardsDir!.path}${Platform.pathSeparator}$safeId.json');
  }

  static String _sanitizeId(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    if (cleaned.isEmpty) {
      throw ArgumentError.value(raw, 'id', 'Invalid board id');
    }
    return cleaned;
  }

  Future<void> _atomicWriteString(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    try {
      await tmp.rename(target.path);
    } on FileSystemException {
      // Windows rename fails when destination exists; replace explicitly.
      if (target.existsSync()) {
        await target.delete();
      }
      await tmp.rename(target.path);
    }
  }

  Future<void> _loadOrRebuildIndex() async {
    final file = _indexFile;
    if (file.existsSync()) {
      try {
        final raw = await file.readAsString();
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _lastOpenedBoardId = map['lastOpenedBoardId'] as String?;
        final storedDeviceId = map['deviceId'] as String?;
        _deviceId = (storedDeviceId != null && storedDeviceId.isNotEmpty)
            ? storedDeviceId
            : _uuid.v4();
        final list = map['boards'];
        if (list is List) {
          _cachedMeta = list
              .whereType<Map<String, dynamic>>()
              .map(BoardMeta.fromJson)
              .where((m) => m.id.isNotEmpty && _boardFile(m.id).existsSync())
              .toList(growable: true);
          _sortMeta();
          return;
        }
      } catch (_) {
        // Fall through to full directory scan recovery.
      }
    }
    await _rebuildIndexFromFiles();
  }

  Future<void> _rebuildIndexFromFiles() async {
    final recovered = <BoardMeta>[];
    if (_boardsDir!.existsSync()) {
      await for (final entity in _boardsDir!.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.json')) {
          try {
            final raw = await entity.readAsString();
            final doc = BoardDocument.fromJson(
              jsonDecode(raw) as Map<String, dynamic>,
            );
            if (doc.id.isNotEmpty) {
              recovered.add(doc.toMeta());
            }
          } catch (_) {
            // Skip corrupted file without crashing startup.
          }
        }
      }
    }
    _cachedMeta = recovered;
    _sortMeta();
    if (_deviceId.isEmpty) {
      _deviceId = _uuid.v4();
    }
    if (_lastOpenedBoardId == null ||
        !_cachedMeta.any((m) => m.id == _lastOpenedBoardId)) {
      _lastOpenedBoardId = _cachedMeta.isNotEmpty ? _cachedMeta.first.id : null;
    }
    await _saveIndex();
  }

  void _sortMeta() {
    _cachedMeta.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  Future<void> _saveIndex() async {
    if (_deviceId.isEmpty) {
      _deviceId = _uuid.v4();
    }
    final payload = {
      'version': 2,
      'deviceId': _deviceId,
      'lastOpenedBoardId': _lastOpenedBoardId,
      'boards': _cachedMeta.map((m) => m.toJson()).toList(growable: false),
    };
    await _atomicWriteString(_indexFile, jsonEncode(payload));
  }

  Future<String> getDeviceId() async {
    await _ensureReady();
    if (_deviceId.isEmpty) {
      _deviceId = _uuid.v4();
      await _saveIndex();
    }
    return _deviceId;
  }

  /// Saves binary image bytes under content-addressed `assets/<sha256>.<ext>`.
  /// Duplicate images are deduplicated immediately.
  Future<({String hash, String relativePath})> saveImageAsset(
    Uint8List bytes, {
    String ext = 'png',
  }) async {
    await _ensureReady();
    final safeExt = ext.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    final hash = sha256Hex(bytes);
    final relative = '$_assetsDirName/$hash.$finalExt';
    final file = File('${_assetsDir!.path}${Platform.pathSeparator}$hash.$finalExt');
    if (!file.existsSync()) {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(file.path);
      } on FileSystemException {
        if (file.existsSync()) await file.delete();
        await tmp.rename(file.path);
      }
    }
    return (hash: hash, relativePath: relative);
  }

  Future<void> writeImageAssetBytes(
    String hash,
    String ext,
    Uint8List bytes,
  ) async {
    await _ensureReady();
    final safeExt = ext.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    final file = File('${_assetsDir!.path}${Platform.pathSeparator}$hash.$finalExt');
    if (file.existsSync()) return;
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await tmp.rename(file.path);
    } on FileSystemException {
      if (file.existsSync()) await file.delete();
      await tmp.rename(file.path);
    }
  }

  Future<Uint8List?> loadImageAsset(String relativePath) async {
    await _ensureReady();
    final normalized = relativePath.replaceAll('\\', '/');
    if (normalized.isEmpty || normalized.contains('..')) return null;
    final parts = normalized.split('/').where((p) => p.isNotEmpty).toList();
    final full = File('${_rootDir!.path}${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}');
    if (full.existsSync()) {
      return full.readAsBytes();
    }
    final loader = remoteAssetLoader;
    if (loader != null) {
      final m = RegExp(r'^assets/([0-9a-f]{64})\.([a-zA-Z0-9]+)$').firstMatch(normalized);
      if (m != null) {
        final hash = m.group(1)!;
        final ext = m.group(2)!.toLowerCase();
        final bytes = await loader(hash, ext);
        if (bytes != null && bytes.isNotEmpty && sha256Hex(bytes) == hash) {
          await writeImageAssetBytes(hash, ext, bytes);
          return bytes;
        }
      }
    }
    return null;
  }

  Future<List<BoardMeta>> listBoards() async {
    await _ensureReady();
    _sortMeta();
    return List<BoardMeta>.unmodifiable(_cachedMeta);
  }

  Future<String?> getLastOpenedBoardId() async {
    await _ensureReady();
    return _lastOpenedBoardId;
  }

  Future<void> setLastOpenedBoardId(String id) async {
    await _ensureReady();
    if (_lastOpenedBoardId == id) return;
    _lastOpenedBoardId = id;
    await _saveIndex();
  }

  Future<BoardDocument> loadOrCreateInitialBoard() async {
    await _ensureReady();
    if (_lastOpenedBoardId != null) {
      final doc = await loadBoard(_lastOpenedBoardId!);
      if (doc != null) return doc;
    }
    if (_cachedMeta.isNotEmpty) {
      final doc = await loadBoard(_cachedMeta.first.id);
      if (doc != null) {
        _lastOpenedBoardId = doc.id;
        await _saveIndex();
        return doc;
      }
    }
    return createBoard(title: '未命名白板');
  }

  Future<BoardDocument> createBoard({
    String title = '未命名白板',
    PaperStyle paperStyle = PaperStyle.dotGrid,
    bool darkCanvas = false,
  }) async {
    await _ensureReady();
    final now = DateTime.now().millisecondsSinceEpoch;
    final doc = BoardDocument(
      id: _uuid.v4(),
      title: title,
      paperStyle: paperStyle,
      darkCanvas: darkCanvas,
      viewport: const BoardViewportData(),
      strokes: <Stroke>[],
      items: <BoardItem>[],
      createdAtMs: now,
      updatedAtMs: now,
      deviceId: _deviceId,
    );
    await saveBoard(doc);
    _lastOpenedBoardId = doc.id;
    await _saveIndex();
    return doc;
  }

  Future<BoardDocument?> loadBoard(String id) async {
    await _ensureReady();
    final file = _boardFile(id);
    if (!file.existsSync()) return null;
    try {
      final raw = await file.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return BoardDocument.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<List<Stroke>> loadPreviewStrokes(
    String id, {
    int maxStrokes = 200,
  }) async {
    final doc = await loadBoard(id);
    if (doc == null) return const [];
    if (doc.strokes.length <= maxStrokes) return doc.strokes;
    return doc.strokes.sublist(0, maxStrokes);
  }

  Future<({List<Stroke> strokes, List<BoardItem> items})> loadPreview(
    String id, {
    int maxStrokes = 200,
    int maxItems = 100,
  }) async {
    final doc = await loadBoard(id);
    if (doc == null) return (strokes: const <Stroke>[], items: const <BoardItem>[]);
    final strokes = doc.strokes.length <= maxStrokes
        ? doc.strokes
        : doc.strokes.sublist(0, maxStrokes);
    final items = doc.items.length <= maxItems
        ? doc.items
        : doc.items.sublist(0, maxItems);
    return (strokes: strokes, items: items);
  }

  Future<void> saveBoard(BoardDocument doc, {bool notifySync = true}) async {
    await _ensureReady();
    final file = _boardFile(doc.id);
    if (doc.deviceId.isEmpty && _deviceId.isNotEmpty) {
      doc.deviceId = _deviceId;
    }
    // Extract plain JSON maps on the UI isolate (never pass ui.Path caches into Isolate.run).
    final plainMap = doc.toJson();
    final totalEntries = doc.strokes.length + doc.items.length;
    final encoded = totalEntries > _isolateEncodeThreshold
        ? await Isolate.run(() => jsonEncode(plainMap))
        : jsonEncode(plainMap);
    await _atomicWriteString(file, encoded);
    final meta = doc.toMeta();
    final idx = _cachedMeta.indexWhere((m) => m.id == doc.id);
    if (idx >= 0) {
      _cachedMeta[idx] = meta;
    } else {
      _cachedMeta.add(meta);
    }
    _sortMeta();
    await _saveIndex();
    if (notifySync) {
      onBoardSaved?.call(doc.id);
    }
  }

  Future<BoardDocument> duplicateBoard(String sourceId) async {
    await _ensureReady();
    final source = await loadBoard(sourceId);
    if (source == null) {
      throw StateError('Source board not found: $sourceId');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final itemIdMap = <String, String>{};
    for (final item in source.items) {
      itemIdMap[item.id] = _uuid.v4();
    }
    final copiedItems = source.items.map((item) {
      final newItemId = itemIdMap[item.id]!;
      return switch (item) {
        StickyNoteItem s => s.copyWith(id: newItemId, createdAtMs: now, updatedAtMs: now),
        TextItem t => t.copyWith(id: newItemId, createdAtMs: now, updatedAtMs: now),
        ShapeItem s => s.copyWith(id: newItemId, createdAtMs: now, updatedAtMs: now),
        ConnectorItem c => c.copyWith(
            id: newItemId,
            startItemId: c.startItemId != null ? itemIdMap[c.startItemId] : null,
            endItemId: c.endItemId != null ? itemIdMap[c.endItemId] : null,
            createdAtMs: now,
            updatedAtMs: now,
          ),
        ImageItem img => img.copyWith(id: newItemId, createdAtMs: now, updatedAtMs: now),
      };
    }).toList(growable: true);

    final copiedScenes = source.scenes
        .map((sc) => sc.copyWith(id: _uuid.v4(), createdAtMs: now, updatedAtMs: now))
        .toList(growable: true);

    final copy = BoardDocument(
      id: _uuid.v4(),
      title: '${source.title} 副本',
      paperStyle: source.paperStyle,
      darkCanvas: source.darkCanvas,
      viewport: source.viewport,
      strokes: source.strokes
          .map((s) => s.copyWith(id: _uuid.v4()))
          .toList(growable: true),
      items: copiedItems,
      scenes: copiedScenes,
      starred: source.starred,
      createdAtMs: now,
      updatedAtMs: now,
      deviceId: _deviceId,
    );
    await saveBoard(copy);
    return copy;
  }

  Future<bool> toggleStarBoard(String id) async {
    final doc = await loadBoard(id);
    if (doc == null) return false;
    doc.starred = !doc.starred;
    doc.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await saveBoard(doc);
    return doc.starred;
  }

  Future<void> renameBoard(String id, String title) async {
    final doc = await loadBoard(id);
    if (doc == null) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    doc.title = trimmed;
    doc.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await saveBoard(doc);
  }

  Future<void> deleteBoard(String id, {bool notifySync = true}) async {
    await _ensureReady();
    final file = _boardFile(id);
    if (file.existsSync()) {
      await file.delete();
    }
    _cachedMeta.removeWhere((m) => m.id == id);
    if (_lastOpenedBoardId == id) {
      _lastOpenedBoardId = _cachedMeta.isNotEmpty ? _cachedMeta.first.id : null;
    }
    await _saveIndex();
    if (notifySync) {
      onBoardDeleted?.call(id);
    }
  }

  Future<BoardDocument> importBoard(BoardDocument imported) async {
    await _ensureReady();
    final now = DateTime.now().millisecondsSinceEpoch;
    final itemIdMap = <String, String>{};
    for (final item in imported.items) {
      itemIdMap[item.id] = _uuid.v4();
    }
    final freshItems = imported.items.map((item) {
      final nid = itemIdMap[item.id]!;
      return switch (item) {
        StickyNoteItem s => s.copyWith(id: nid),
        TextItem t => t.copyWith(id: nid),
        ShapeItem s => s.copyWith(id: nid),
        ConnectorItem c => c.copyWith(
            id: nid,
            startItemId: c.startItemId != null ? itemIdMap[c.startItemId] : null,
            endItemId: c.endItemId != null ? itemIdMap[c.endItemId] : null,
          ),
        ImageItem img => img.copyWith(id: nid),
      };
    }).toList(growable: true);

    final freshScenes = imported.scenes
        .map((sc) => sc.copyWith(id: _uuid.v4()))
        .toList(growable: true);

    final fresh = BoardDocument(
      id: _uuid.v4(),
      title: imported.title.trim().isEmpty ? '导入的白板' : imported.title.trim(),
      paperStyle: imported.paperStyle,
      darkCanvas: imported.darkCanvas,
      viewport: imported.viewport,
      strokes: imported.strokes
          .map((s) => s.copyWith(id: _uuid.v4()))
          .toList(growable: true),
      items: freshItems,
      scenes: freshScenes,
      starred: imported.starred,
      createdAtMs: now,
      updatedAtMs: now,
      deviceId: _deviceId,
    );
    await saveBoard(fresh);
    _lastOpenedBoardId = fresh.id;
    await _saveIndex();
    return fresh;
  }
}
