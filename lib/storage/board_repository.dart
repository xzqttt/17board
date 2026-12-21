import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/board.dart';
import '../models/stroke.dart';

class BoardRepository {
  // ignore: prefer_initializing_formals
  BoardRepository({Directory? overrideDir}) : _overrideDir = overrideDir;

  static const Uuid _uuid = Uuid();
  static const String _indexFileName = 'index.json';
  static const String _boardsDirName = 'boards';

  final Directory? _overrideDir;
  Directory? _rootDir;
  Directory? _boardsDir;

  String? _lastOpenedBoardId;
  List<BoardMeta> _cachedMeta = <BoardMeta>[];

  Future<void> _ensureReady() async {
    if (_rootDir != null && _boardsDir != null) return;
    final base = _overrideDir ?? await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}17board');
    final boards = Directory('${root.path}${Platform.pathSeparator}$_boardsDirName');
    if (!root.existsSync()) {
      await root.create(recursive: true);
    }
    if (!boards.existsSync()) {
      await boards.create(recursive: true);
    }
    _rootDir = root;
    _boardsDir = boards;
    await _loadOrRebuildIndex();
  }

  File get _indexFile =>
      File('${_rootDir!.path}${Platform.pathSeparator}$_indexFileName');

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
    final payload = {
      'version': 1,
      'lastOpenedBoardId': _lastOpenedBoardId,
      'boards': _cachedMeta.map((m) => m.toJson()).toList(growable: false),
    };
    await _atomicWriteString(_indexFile, jsonEncode(payload));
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
      createdAtMs: now,
      updatedAtMs: now,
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

  Future<void> saveBoard(BoardDocument doc) async {
    await _ensureReady();
    final file = _boardFile(doc.id);
    await _atomicWriteString(file, jsonEncode(doc.toJson()));
    final meta = doc.toMeta();
    final idx = _cachedMeta.indexWhere((m) => m.id == doc.id);
    if (idx >= 0) {
      _cachedMeta[idx] = meta;
    } else {
      _cachedMeta.add(meta);
    }
    _sortMeta();
    await _saveIndex();
  }

  Future<BoardDocument> duplicateBoard(String sourceId) async {
    await _ensureReady();
    final source = await loadBoard(sourceId);
    if (source == null) {
      throw StateError('Source board not found: $sourceId');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = BoardDocument(
      id: _uuid.v4(),
      title: '${source.title} 副本',
      paperStyle: source.paperStyle,
      darkCanvas: source.darkCanvas,
      viewport: source.viewport,
      strokes: source.strokes
          .map((s) => s.copyWith(id: _uuid.v4()))
          .toList(growable: true),
      createdAtMs: now,
      updatedAtMs: now,
    );
    await saveBoard(copy);
    return copy;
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

  Future<void> deleteBoard(String id) async {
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
  }

  Future<BoardDocument> importBoard(BoardDocument imported) async {
    await _ensureReady();
    final now = DateTime.now().millisecondsSinceEpoch;
    final fresh = BoardDocument(
      id: _uuid.v4(),
      title: imported.title.trim().isEmpty ? '导入的白板' : imported.title.trim(),
      paperStyle: imported.paperStyle,
      darkCanvas: imported.darkCanvas,
      viewport: imported.viewport,
      strokes: imported.strokes
          .map((s) => s.copyWith(id: s.id.isEmpty ? _uuid.v4() : _uuid.v4()))
          .toList(growable: true),
      createdAtMs: now,
      updatedAtMs: now,
    );
    await saveBoard(fresh);
    _lastOpenedBoardId = fresh.id;
    await _saveIndex();
    return fresh;
  }
}
