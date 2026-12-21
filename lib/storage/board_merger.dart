import 'dart:math' as math;

import '../models/board.dart';
import '../models/board_item.dart';
import '../models/stroke.dart';

/// Deterministic element-level LWW + tombstone merger mirroring `server/merge.go`.
class BoardMerger {
  const BoardMerger._();

  static const int tombstoneRetentionMs = 30 * 24 * 60 * 60 * 1000;

  static BoardDocument merge(
    BoardDocument local,
    BoardDocument remote, {
    bool preserveLocalViewport = true,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final cutoff = now - tombstoneRetentionMs;

    final remoteWinsMeta = _docWins(remote, local);
    final winner = remoteWinsMeta ? remote : local;
    final loser = remoteWinsMeta ? local : remote;

    final deleted = <String, int>{};
    for (final src in [local.deletedIds, remote.deletedIds]) {
      src.forEach((id, ts) {
        if (ts < cutoff) return;
        final prev = deleted[id];
        if (prev == null || ts > prev) {
          deleted[id] = ts;
        }
      });
    }

    final mergedStrokes = _mergeStrokes(local.strokes, remote.strokes, deleted);
    final mergedItems = _mergeItems(local.items, remote.items, deleted);
    final mergedScenes = _mergeScenes(winner.scenes, loser.scenes, deleted);

    final createdAt = (local.createdAtMs > 0 &&
            (remote.createdAtMs == 0 || local.createdAtMs < remote.createdAtMs))
        ? local.createdAtMs
        : (remote.createdAtMs > 0 ? remote.createdAtMs : local.createdAtMs);

    return BoardDocument(
      id: local.id,
      title: winner.title,
      paperStyle: winner.paperStyle,
      darkCanvas: winner.darkCanvas,
      starred: winner.starred,
      viewport: preserveLocalViewport ? local.viewport : remote.viewport,
      strokes: mergedStrokes,
      items: mergedItems,
      scenes: mergedScenes,
      createdAtMs: createdAt,
      updatedAtMs: math.max(local.updatedAtMs, remote.updatedAtMs),
      schemaVersion: math.max(local.schemaVersion, remote.schemaVersion),
      rev: math.max(local.rev, remote.rev),
      deviceId: winner.deviceId.isNotEmpty ? winner.deviceId : local.deviceId,
      deletedIds: deleted,
    );
  }

  static bool hasContentDifference(BoardDocument a, BoardDocument b) {
    if (a.title != b.title ||
        a.paperStyle != b.paperStyle ||
        a.darkCanvas != b.darkCanvas ||
        a.starred != b.starred ||
        a.strokes.length != b.strokes.length ||
        a.items.length != b.items.length ||
        a.scenes.length != b.scenes.length ||
        a.deletedIds.length != b.deletedIds.length) {
      return true;
    }

    for (var i = 0; i < a.strokes.length; i++) {
      final sa = a.strokes[i];
      final sb = b.strokes[i];
      if (sa.id != sb.id ||
          sa.updatedAtMs != sb.updatedAtMs ||
          sa.zIndex != sb.zIndex ||
          sa.colorValue != sb.colorValue ||
          sa.size != sb.size) {
        return true;
      }
    }
    for (var i = 0; i < a.items.length; i++) {
      final ia = a.items[i];
      final ib = b.items[i];
      if (ia.id != ib.id ||
          ia.updatedAtMs != ib.updatedAtMs ||
          ia.rev != ib.rev ||
          ia.zIndex != ib.zIndex) {
        return true;
      }
    }
    for (var i = 0; i < a.scenes.length; i++) {
      final xa = a.scenes[i];
      final xb = b.scenes[i];
      if (xa.id != xb.id ||
          xa.updatedAtMs != xb.updatedAtMs ||
          xa.title != xb.title) {
        return true;
      }
    }
    for (final entry in a.deletedIds.entries) {
      if (b.deletedIds[entry.key] != entry.value) return true;
    }
    return false;
  }

  static bool _docWins(BoardDocument a, BoardDocument b) {
    if (a.updatedAtMs != b.updatedAtMs) return a.updatedAtMs > b.updatedAtMs;
    if (a.rev != b.rev) return a.rev > b.rev;
    return a.deviceId.compareTo(b.deviceId) < 0;
  }

  static int _strokeTime(Stroke s) =>
      s.updatedAtMs > 0 ? s.updatedAtMs : s.createdAtMs;

  static int _itemTime(BoardItem i) =>
      i.updatedAtMs > 0 ? i.updatedAtMs : i.createdAtMs;

  static int _sceneTime(BoardScene s) =>
      s.updatedAtMs > 0 ? s.updatedAtMs : s.createdAtMs;

  static List<Stroke> _mergeStrokes(
    List<Stroke> local,
    List<Stroke> remote,
    Map<String, int> deleted,
  ) {
    final byId = <String, Stroke>{};
    void consider(Stroke s) {
      final prev = byId[s.id];
      if (prev == null) {
        byId[s.id] = s;
        return;
      }
      final st = _strokeTime(s);
      final pt = _strokeTime(prev);
      if (st > pt || (st == pt && s.zIndex >= prev.zIndex)) {
        byId[s.id] = s;
      }
    }

    for (final s in local) {
      consider(s);
    }
    for (final s in remote) {
      consider(s);
    }

    final out = <Stroke>[];
    byId.forEach((id, stroke) {
      final delTs = deleted[id];
      if (delTs != null && delTs >= _strokeTime(stroke)) {
        return;
      }
      deleted.remove(id);
      out.add(stroke);
    });

    out.sort((a, b) {
      final zc = a.zIndex.compareTo(b.zIndex);
      if (zc != 0) return zc;
      final cc = a.createdAtMs.compareTo(b.createdAtMs);
      if (cc != 0) return cc;
      return a.id.compareTo(b.id);
    });
    return out;
  }

  static List<BoardItem> _mergeItems(
    List<BoardItem> local,
    List<BoardItem> remote,
    Map<String, int> deleted,
  ) {
    final byId = <String, BoardItem>{};
    void consider(BoardItem item) {
      final prev = byId[item.id];
      if (prev == null) {
        byId[item.id] = item;
        return;
      }
      final it = _itemTime(item);
      final pt = _itemTime(prev);
      if (it > pt || (it == pt && item.rev >= prev.rev)) {
        byId[item.id] = item;
      }
    }

    for (final item in local) {
      consider(item);
    }
    for (final item in remote) {
      consider(item);
    }

    final out = <BoardItem>[];
    byId.forEach((id, item) {
      final delTs = deleted[id];
      if (delTs != null && delTs >= _itemTime(item)) {
        return;
      }
      deleted.remove(id);
      out.add(item);
    });

    out.sort((a, b) {
      final zc = a.zIndex.compareTo(b.zIndex);
      if (zc != 0) return zc;
      final cc = a.createdAtMs.compareTo(b.createdAtMs);
      if (cc != 0) return cc;
      return a.id.compareTo(b.id);
    });
    return out;
  }

  static List<BoardScene> _mergeScenes(
    List<BoardScene> primary,
    List<BoardScene> secondary,
    Map<String, int> deleted,
  ) {
    final byId = <String, BoardScene>{};
    final order = <String>[];
    void add(BoardScene sc) {
      final prev = byId[sc.id];
      if (prev == null) {
        byId[sc.id] = sc;
        order.add(sc.id);
        return;
      }
      if (_sceneTime(sc) > _sceneTime(prev)) {
        byId[sc.id] = sc;
      }
    }

    for (final sc in primary) {
      add(sc);
    }
    for (final sc in secondary) {
      add(sc);
    }

    final out = <BoardScene>[];
    for (final id in order) {
      final sc = byId[id]!;
      final delTs = deleted[id];
      if (delTs != null && delTs >= _sceneTime(sc)) {
        continue;
      }
      deleted.remove(id);
      out.add(sc);
    }
    return out;
  }
}
