import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/board.dart';
import '../models/board_item.dart';
import 'board_merger.dart';
import 'board_repository.dart';
import 'http_sync_backend.dart';
import 'image_cache_manager.dart';

enum CloudSyncStatus { disabled, syncing, synced, offline, error }

class SyncCoordinator extends ChangeNotifier {
  SyncCoordinator({
    required this.repository,
    this.imageCache,
    this.onRemoteBoardMerged,
    this.onRemoteBoardDeleted,
  });

  final BoardRepository repository;
  ImageCacheManager? imageCache;
  void Function(BoardDocument merged)? onRemoteBoardMerged;
  void Function(String boardId)? onRemoteBoardDeleted;

  bool _enabled = false;
  bool get enabled => _enabled;

  String _serverUrl = defaultSyncServerUrl;
  String get serverUrl => _serverUrl;

  String _spaceId = '';
  String get spaceId => _spaceId;

  String _token = '';
  String _deviceId = '';
  int _lastCursor = 0;

  final Set<String> _pendingPushIds = <String>{};
  final Set<String> _pendingDeleteIds = <String>{};
  final Set<String> _uploadedAssetHashes = <String>{};

  int get pendingCount => _pendingPushIds.length + _pendingDeleteIds.length;

  CloudSyncStatus _status = CloudSyncStatus.disabled;
  CloudSyncStatus get status => _status;

  bool _wsConnected = false;
  bool get wsConnected => _wsConnected;

  String? _lastError;
  String? get lastError => _lastError;

  int? _lastSyncedAtMs;
  int? get lastSyncedAtMs => _lastSyncedAtMs;

  int _remoteRevision = 0;
  int get remoteRevision => _remoteRevision;

  HttpBoardSyncBackend? _backend;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _wsReconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _debouncePushTimer;
  int _wsRetryAttempt = 0;

  Future<void>? _activeSync;
  bool _rerunRequested = false;
  bool _disposed = false;

  static String _defaultDeviceName() {
    if (kIsWeb) return 'Web';
    try {
      if (Platform.isIOS) return 'iPhone/iPad';
      if (Platform.isAndroid) return 'Android';
      if (Platform.isMacOS) return 'macOS';
      if (Platform.isWindows) return 'Windows';
      if (Platform.isLinux) return 'Linux';
    } catch (_) {}
    return '17board Device';
  }

  Future<void> initialize() async {
    _deviceId = await repository.getDeviceId();
    repository.onBoardSaved = _handleLocalBoardSaved;
    repository.onBoardDeleted = _handleLocalBoardDeleted;
    repository.remoteAssetLoader = _loadRemoteAsset;

    await _loadState();
    if (_enabled && _token.isNotEmpty) {
      _backend = HttpBoardSyncBackend(serverUrl: _serverUrl, token: _token);
      _setStatus(CloudSyncStatus.syncing);
      _startTimers();
      _connectWebSocket();
      unawaited(syncNow());
    }
  }

  void _setStatus(CloudSyncStatus next, {String? error}) {
    if (_disposed) return;
    _status = next;
    _lastError = error;
    notifyListeners();
  }

  Future<void> _loadState() async {
    try {
      final file = await repository.syncStateFile();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _enabled = (map['enabled'] as bool?) ?? false;
      _serverUrl = HttpBoardSyncBackend.normalizeServerUrl(
        (map['serverUrl'] as String?) ?? defaultSyncServerUrl,
      );
      _spaceId = (map['spaceId'] as String?) ?? '';
      _token = (map['token'] as String?) ?? '';
      _lastCursor = (map['lastCursor'] as num?)?.toInt() ?? 0;
      _lastSyncedAtMs = (map['lastSyncedAtMs'] as num?)?.toInt();

      _pendingPushIds
        ..clear()
        ..addAll((map['pendingPushIds'] as List?)?.whereType<String>() ?? const []);
      _pendingDeleteIds
        ..clear()
        ..addAll((map['pendingDeleteIds'] as List?)?.whereType<String>() ?? const []);
      _uploadedAssetHashes
        ..clear()
        ..addAll(
          (map['uploadedAssetHashes'] as List?)?.whereType<String>() ?? const [],
        );
    } catch (_) {
      // Corrupt state falls back cleanly to local-only mode.
      _enabled = false;
      _token = '';
    }
  }

  Future<void> _saveState() async {
    try {
      final file = await repository.syncStateFile();
      final payload = jsonEncode({
        'enabled': _enabled,
        'serverUrl': _serverUrl,
        'spaceId': _spaceId,
        'token': _token,
        'lastCursor': _lastCursor,
        'lastSyncedAtMs': _lastSyncedAtMs,
        'pendingPushIds': _pendingPushIds.toList(growable: false),
        'pendingDeleteIds': _pendingDeleteIds.toList(growable: false),
        'uploadedAssetHashes': _uploadedAssetHashes.toList(growable: false),
      });
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      try {
        await tmp.rename(file.path);
      } on FileSystemException {
        if (file.existsSync()) await file.delete();
        await tmp.rename(file.path);
      }
    } catch (_) {}
  }

  Future<PairCodeInfo> enableAndCreateSpace({
    String? serverUrl,
    String? deviceName,
  }) async {
    final normalized = HttpBoardSyncBackend.normalizeServerUrl(
      serverUrl ?? _serverUrl,
    );
    if (_deviceId.isEmpty) {
      _deviceId = await repository.getDeviceId();
    }
    final tempBackend = HttpBoardSyncBackend(serverUrl: normalized);
    final result = await tempBackend.createPairSpace(
      deviceId: _deviceId,
      deviceName: deviceName ?? _defaultDeviceName(),
    );

    _serverUrl = normalized;
    _spaceId = result.spaceId;
    _token = result.token;
    _lastCursor = result.cursor;
    _enabled = true;
    _uploadedAssetHashes.clear();
    _pendingDeleteIds.clear();
    _pendingPushIds.clear();
    final locals = await repository.listBoards();
    for (final m in locals) {
      _pendingPushIds.add(m.id);
    }
    _backend = HttpBoardSyncBackend(serverUrl: _serverUrl, token: _token);
    await _saveState();
    _setStatus(CloudSyncStatus.syncing);
    _startTimers();
    _connectWebSocket();
    unawaited(syncNow());
    return result.codeInfo;
  }

  Future<void> joinSpace(
    String code, {
    String? serverUrl,
    String? deviceName,
  }) async {
    final normalized = HttpBoardSyncBackend.normalizeServerUrl(
      serverUrl ?? _serverUrl,
    );
    if (_deviceId.isEmpty) {
      _deviceId = await repository.getDeviceId();
    }
    final tempBackend = HttpBoardSyncBackend(serverUrl: normalized);
    final result = await tempBackend.joinPairSpace(
      code: code.trim(),
      deviceId: _deviceId,
      deviceName: deviceName ?? _defaultDeviceName(),
    );

    _serverUrl = normalized;
    _spaceId = result.spaceId;
    _token = result.token;
    _lastCursor = result.cursor;
    _enabled = true;
    _uploadedAssetHashes.clear();
    _pendingDeleteIds.clear();
    _pendingPushIds.clear();
    final locals = await repository.listBoards();
    for (final m in locals) {
      _pendingPushIds.add(m.id);
    }
    _backend = HttpBoardSyncBackend(serverUrl: _serverUrl, token: _token);
    await _saveState();
    _setStatus(CloudSyncStatus.syncing);
    _startTimers();
    _connectWebSocket();
    await syncNow();
  }

  Future<PairCodeInfo> generateNewPairCode() async {
    final backend = _backend;
    if (!_enabled || backend == null) {
      throw StateError('Sync is not enabled');
    }
    return backend.requestPairCode();
  }

  Future<void> disconnect() async {
    _stopTimersAndWS();
    _enabled = false;
    _token = '';
    _spaceId = '';
    _lastCursor = 0;
    _pendingPushIds.clear();
    _pendingDeleteIds.clear();
    _uploadedAssetHashes.clear();
    _backend = null;
    await _saveState();
    _setStatus(CloudSyncStatus.disabled);
  }

  void _handleLocalBoardSaved(String boardId) {
    if (!_enabled || _disposed) return;
    _pendingDeleteIds.remove(boardId);
    _pendingPushIds.add(boardId);
    unawaited(_saveState());
    _debouncePushTimer?.cancel();
    _debouncePushTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(syncNow());
    });
    notifyListeners();
  }

  void _handleLocalBoardDeleted(String boardId) {
    if (!_enabled || _disposed) return;
    _pendingPushIds.remove(boardId);
    _pendingDeleteIds.add(boardId);
    unawaited(_saveState());
    unawaited(syncNow());
    notifyListeners();
  }

  Future<Uint8List?> _loadRemoteAsset(String assetHash, String ext) async {
    final backend = _backend;
    if (!_enabled || backend == null) return null;
    try {
      return await backend.downloadAsset(assetHash, ext: ext);
    } catch (_) {
      return null;
    }
  }

  void onAppResumed() {
    if (!_enabled || _disposed) return;
    if (!_wsConnected) {
      _connectWebSocket();
    }
    unawaited(syncNow());
  }

  Future<void> syncNow() {
    final backend = _backend;
    if (!_enabled || backend == null || _disposed) return Future<void>.value();
    if (_activeSync != null) {
      _rerunRequested = true;
      return _activeSync!;
    }
    final future = _runSyncLoop(backend);
    _activeSync = future;
    return future.whenComplete(() {
      if (identical(_activeSync, future)) {
        _activeSync = null;
      }
    });
  }

  Future<void> _runSyncLoop(HttpBoardSyncBackend backend) async {
    _setStatus(CloudSyncStatus.syncing);

    try {
      do {
        _rerunRequested = false;

        // 1. Flush pending deletes.
        final deletes = _pendingDeleteIds.toList(growable: false);
        for (final id in deletes) {
          await backend.deleteBoard(id);
          _pendingDeleteIds.remove(id);
        }

        // 2. Flush pending board pushes (with CAS image pre-upload).
        final pushes = _pendingPushIds.toList(growable: false);
        for (final id in pushes) {
          final doc = await repository.loadBoard(id);
          if (doc == null) {
            _pendingPushIds.remove(id);
            continue;
          }
          await _uploadMissingAssetsForBoard(backend, doc);
          final res = await backend.pushBoardMerged(doc, baseRev: doc.rev);
          _pendingPushIds.remove(id);
          final currentLocal = await repository.loadBoard(id);
          final merged = currentLocal != null
              ? BoardMerger.merge(
                  currentLocal,
                  res.merged,
                  preserveLocalViewport: true,
                )
              : res.merged;
          merged.rev = res.rev;
          if (currentLocal == null ||
              BoardMerger.hasContentDifference(currentLocal, merged) ||
              currentLocal.rev != merged.rev) {
            await repository.saveBoard(merged, notifySync: false);
          }
          if (currentLocal == null ||
              BoardMerger.hasContentDifference(currentLocal, merged)) {
            onRemoteBoardMerged?.call(merged);
          }
        }

        // 3. Pull remote changes since lastCursor (authoritative cursor advance).
        final changes = await backend.pullUpdates(sinceCursor: _lastCursor);
        var pulledAny = false;
        for (final deletedId in changes.deletedBoardIds) {
          await repository.deleteBoard(deletedId, notifySync: false);
          _pendingPushIds.remove(deletedId);
          _pendingDeleteIds.remove(deletedId);
          pulledAny = true;
          onRemoteBoardDeleted?.call(deletedId);
        }

        for (final remoteDoc in changes.boards) {
          final local = await repository.loadBoard(remoteDoc.id);
          if (local == null) {
            await repository.saveBoard(remoteDoc, notifySync: false);
            await _hydrateAssetsForBoard(remoteDoc);
            pulledAny = true;
            onRemoteBoardMerged?.call(remoteDoc);
          } else {
            final merged = BoardMerger.merge(
              local,
              remoteDoc,
              preserveLocalViewport: true,
            );
            final changed = BoardMerger.hasContentDifference(local, merged);
            if (changed || local.rev != merged.rev) {
              await repository.saveBoard(merged, notifySync: false);
            }
            if (changed) {
              await _hydrateAssetsForBoard(merged);
              pulledAny = true;
              onRemoteBoardMerged?.call(merged);
            }
          }
        }
        if (pulledAny) {
          _remoteRevision++;
        }

        if (changes.cursor > _lastCursor) {
          _lastCursor = changes.cursor;
        }
        _lastSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        await _saveState();
      } while (_rerunRequested && _enabled && !_disposed);

      _setStatus(CloudSyncStatus.synced);
    } on SocketException {
      _setStatus(CloudSyncStatus.offline, error: '网络不可用，已转为离线队列');
    } on TimeoutException {
      _setStatus(CloudSyncStatus.offline, error: '连接超时，稍后自动重试');
    } on SyncHttpException catch (e) {
      if (e.statusCode == 401) {
        _setStatus(CloudSyncStatus.error, error: '设备配对已失效，请重新连接');
      } else {
        _setStatus(CloudSyncStatus.error, error: e.message);
      }
    } catch (e) {
      _setStatus(CloudSyncStatus.error, error: e.toString());
    }
  }

  static String _extFromRelativePath(String relativePath) {
    final dot = relativePath.lastIndexOf('.');
    if (dot < 0 || dot == relativePath.length - 1) return 'png';
    return relativePath.substring(dot + 1).toLowerCase();
  }

  Future<void> _uploadMissingAssetsForBoard(
    HttpBoardSyncBackend backend,
    BoardDocument doc,
  ) async {
    for (final item in doc.items) {
      if (item is! ImageItem) continue;
      if (item.assetHash.isEmpty || _uploadedAssetHashes.contains(item.assetHash)) {
        continue;
      }
      final bytes = await repository.loadImageAsset(item.relativePath);
      if (bytes == null || bytes.isEmpty) continue;
      final ext = _extFromRelativePath(item.relativePath);
      await backend.uploadAsset(item.assetHash, bytes, ext: ext);
      _uploadedAssetHashes.add(item.assetHash);
    }
  }

  Future<void> _hydrateAssetsForBoard(BoardDocument doc) async {
    var hydratedAny = false;
    for (final item in doc.items) {
      if (item is! ImageItem || item.assetHash.isEmpty) continue;
      final bytes = await repository.loadImageAsset(item.relativePath);
      if (bytes != null && bytes.isNotEmpty) {
        _uploadedAssetHashes.add(item.assetHash);
        imageCache?.clearFailed(item.relativePath);
        hydratedAny = true;
      }
    }
    if (hydratedAny) {
      imageCache?.notifyImageAvailable();
    }
  }

  void _startTimers() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_enabled && !_disposed) {
        unawaited(syncNow());
      }
    });
  }

  void _connectWebSocket() {
    final backend = _backend;
    if (!_enabled || backend == null || _disposed) return;
    _wsReconnectTimer?.cancel();
    unawaited(_wsSub?.cancel());
    _wsSub = null;
    unawaited(_ws?.close());
    _ws = null;

    unawaited(() async {
      try {
        final socket = await backend.connectWebSocket();
        if (_disposed || !_enabled) {
          await socket.close();
          return;
        }
        socket.pingInterval = const Duration(seconds: 25);
        _ws = socket;
        _wsConnected = true;
        _wsRetryAttempt = 0;
        notifyListeners();

        _wsSub = socket.listen(
          (dynamic message) {
            if (message is! String) return;
            try {
              final map = jsonDecode(message);
              if (map is! Map<String, dynamic>) return;
              final sender = map['deviceId'] as String?;
              if (sender != null && sender == _deviceId) return;
              unawaited(syncNow());
            } catch (_) {}
          },
          onDone: _scheduleWsReconnect,
          onError: (_) => _scheduleWsReconnect(),
          cancelOnError: true,
        );
      } catch (_) {
        _scheduleWsReconnect();
      }
    }());
  }

  void _scheduleWsReconnect() {
    if (_disposed || !_enabled) return;
    _wsConnected = false;
    notifyListeners();
    _wsReconnectTimer?.cancel();
    const backoffSeconds = [2, 4, 8, 15, 30];
    final delay = backoffSeconds[
        _wsRetryAttempt < backoffSeconds.length
            ? _wsRetryAttempt
            : backoffSeconds.length - 1];
    _wsRetryAttempt++;
    _wsReconnectTimer = Timer(Duration(seconds: delay), () {
      if (_enabled && !_disposed) {
        _connectWebSocket();
      }
    });
  }

  void _stopTimersAndWS() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _debouncePushTimer?.cancel();
    _debouncePushTimer = null;
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    unawaited(_wsSub?.cancel());
    _wsSub = null;
    unawaited(_ws?.close());
    _ws = null;
    _wsConnected = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimersAndWS();
    repository.onBoardSaved = null;
    repository.onBoardDeleted = null;
    repository.remoteAssetLoader = null;
    super.dispose();
  }
}
