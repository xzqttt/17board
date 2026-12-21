import 'dart:ui' as ui;

/// Uniform-grid spatial hash index for sub-millisecond viewport culling,
/// hit testing, marquee selection, eraser pruning, and alignment queries.
class SpatialHashIndex {
  SpatialHashIndex({this.cellSize = 256.0, this.maxCellsPerEntry = 64});

  final double cellSize;
  final int maxCellsPerEntry;

  final Map<int, Set<String>> _cells = <int, Set<String>>{};
  final Map<String, List<int>> _entryCells = <String, List<int>>{};
  final Set<String> _largeIds = <String>{};

  static int _packKey(int cx, int cy) {
    // Pack signed 26-bit cell coordinates into a single Dart 64-bit int.
    return ((cx + 0x2000000) << 26) | ((cy + 0x2000000) & 0x3FFFFFF);
  }

  void clear() {
    _cells.clear();
    _entryCells.clear();
    _largeIds.clear();
  }

  void rebuild(Iterable<({String id, ui.Rect bounds})> entries) {
    clear();
    for (final entry in entries) {
      upsert(entry.id, entry.bounds);
    }
  }

  void remove(String id) {
    _largeIds.remove(id);
    final keys = _entryCells.remove(id);
    if (keys == null) return;
    for (final key in keys) {
      final bucket = _cells[key];
      if (bucket == null) continue;
      bucket.remove(id);
      if (bucket.isEmpty) {
        _cells.remove(key);
      }
    }
  }

  void upsert(String id, ui.Rect bounds) {
    remove(id);
    if (bounds.isEmpty ||
        !bounds.left.isFinite ||
        !bounds.top.isFinite ||
        !bounds.right.isFinite ||
        !bounds.bottom.isFinite) {
      _largeIds.add(id);
      return;
    }
    final minX = (bounds.left / cellSize).floor();
    final minY = (bounds.top / cellSize).floor();
    final maxX = (bounds.right / cellSize).floor();
    final maxY = (bounds.bottom / cellSize).floor();
    final count = (maxX - minX + 1) * (maxY - minY + 1);
    if (count > maxCellsPerEntry || count <= 0) {
      _largeIds.add(id);
      return;
    }
    final keys = <int>[];
    for (var cx = minX; cx <= maxX; cx++) {
      for (var cy = minY; cy <= maxY; cy++) {
        final key = _packKey(cx, cy);
        keys.add(key);
        (_cells[key] ??= <String>{}).add(id);
      }
    }
    _entryCells[id] = keys;
  }

  Set<String> queryRect(ui.Rect worldRect) {
    final result = <String>{..._largeIds};
    if (worldRect.isEmpty &&
        worldRect.width == 0 &&
        worldRect.height == 0 &&
        !worldRect.left.isFinite) {
      return result;
    }
    final minX = (worldRect.left / cellSize).floor();
    final minY = (worldRect.top / cellSize).floor();
    final maxX = (worldRect.right / cellSize).floor();
    final maxY = (worldRect.bottom / cellSize).floor();
    final span = (maxX - minX + 1) * (maxY - minY + 1);
    // Guard against huge zoom-out queries scanning millions of empty cells.
    if (span > 4096) {
      result.addAll(_entryCells.keys);
      return result;
    }
    for (var cx = minX; cx <= maxX; cx++) {
      for (var cy = minY; cy <= maxY; cy++) {
        final bucket = _cells[_packKey(cx, cy)];
        if (bucket != null) {
          result.addAll(bucket);
        }
      }
    }
    return result;
  }

  Set<String> queryPoint(ui.Offset point, double radius) {
    final r = radius < 0 ? 0.0 : radius;
    return queryRect(
      ui.Rect.fromLTRB(point.dx - r, point.dy - r, point.dx + r, point.dy + r),
    );
  }
}
