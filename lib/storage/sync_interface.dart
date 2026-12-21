import 'dart:typed_data';

import '../models/board.dart';

enum SyncState { idle, syncing, offline, error }

class SyncChangeSet {
  const SyncChangeSet({
    required this.cursor,
    required this.boards,
    required this.deletedBoardIds,
  });

  final int cursor;
  final List<BoardDocument> boards;
  final List<String> deletedBoardIds;
}

/// Abstract backend contract so Phase 3 cloud sync plugs in cleanly without
/// refactoring local storage, canvas controllers, or UI widgets.
abstract class BoardSyncBackend {
  SyncState get state;

  Future<int> pushBoard(BoardDocument doc, {required int baseRev});

  Future<SyncChangeSet> pullUpdates({required int sinceCursor});

  Future<String> uploadAsset(String assetHash, Uint8List bytes, {String ext = 'png'});

  Future<Uint8List?> downloadAsset(String assetHash, {String ext = 'png'});
}

/// Default no-op local-only backend keeping 17board 100% functional offline.
class LocalOnlySyncBackend implements BoardSyncBackend {
  const LocalOnlySyncBackend();

  @override
  SyncState get state => SyncState.idle;

  @override
  Future<int> pushBoard(BoardDocument doc, {required int baseRev}) async =>
      doc.rev;

  @override
  Future<SyncChangeSet> pullUpdates({required int sinceCursor}) async =>
      SyncChangeSet(
        cursor: sinceCursor,
        boards: const [],
        deletedBoardIds: const [],
      );

  @override
  Future<String> uploadAsset(
    String assetHash,
    Uint8List bytes, {
    String ext = 'png',
  }) async =>
      assetHash;

  @override
  Future<Uint8List?> downloadAsset(
    String assetHash, {
    String ext = 'png',
  }) async =>
      null;
}
