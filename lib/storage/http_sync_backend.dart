import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/board.dart';
import 'sync_interface.dart';

const String defaultSyncServerUrl = 'https://115.191.29.105/17board-sync';

class SyncHttpException implements Exception {
  const SyncHttpException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'SyncHttpException($statusCode): $message';
}

class PairCodeInfo {
  const PairCodeInfo({required this.code, required this.expiresAtMs});

  final String code;
  final int expiresAtMs;
}

class PairCreateResult {
  const PairCreateResult({
    required this.spaceId,
    required this.token,
    required this.codeInfo,
    required this.cursor,
  });

  final String spaceId;
  final String token;
  final PairCodeInfo codeInfo;
  final int cursor;
}

class PairJoinResult {
  const PairJoinResult({
    required this.spaceId,
    required this.token,
    required this.cursor,
  });

  final String spaceId;
  final String token;
  final int cursor;
}

class HttpBoardSyncBackend implements BoardSyncBackend {
  HttpBoardSyncBackend({
    required String serverUrl,
    this.token = '',
  }) : serverUrl = normalizeServerUrl(serverUrl);

  final String serverUrl;
  String token;
  SyncState _state = SyncState.idle;

  @override
  SyncState get state => _state;

  set state(SyncState value) => _state = value;

  static String normalizeServerUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultSyncServerUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Uri _apiUri(String path, [Map<String, String>? query]) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final base = Uri.parse('$serverUrl$cleanPath');
    return query == null ? base : base.replace(queryParameters: query);
  }

  Uri _resolveAssetUri(String urlOrRelative) {
    if (urlOrRelative.startsWith('http://') ||
        urlOrRelative.startsWith('https://')) {
      return Uri.parse(urlOrRelative);
    }
    final clean =
        urlOrRelative.startsWith('/') ? urlOrRelative.substring(1) : urlOrRelative;
    return Uri.parse('$serverUrl/$clean');
  }

  bool _isSameOriginServerUrl(Uri target) {
    final base = Uri.parse(serverUrl);
    return target.scheme == base.scheme &&
        target.host == base.host &&
        target.port == base.port;
  }

  HttpClient _newClient() {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    return client;
  }

  Future<Map<String, dynamic>> _jsonRequest(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    bool auth = true,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final client = _newClient();
    try {
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (auth && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = encoded.length;
        req.add(encoded);
      }
      final resp = await req.close().timeout(timeout);
      final raw = await utf8.decodeStream(resp).timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        String message = 'HTTP ${resp.statusCode}';
        try {
          final parsed = jsonDecode(raw);
          if (parsed is Map && parsed['error'] is String) {
            message = parsed['error'] as String;
          }
        } catch (_) {
          if (raw.trim().isNotEmpty) {
            message = '${uri.path}: ${raw.trim()}';
          }
        }
        throw SyncHttpException(resp.statusCode, message);
      }
      if (raw.trim().isEmpty) return const <String, dynamic>{};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const <String, dynamic>{};
    } finally {
      client.close(force: true);
    }
  }

  Future<PairCreateResult> createPairSpace({
    required String deviceId,
    required String deviceName,
  }) async {
    final res = await _jsonRequest(
      'POST',
      _apiUri('/v1/pair/create'),
      auth: false,
      body: {'deviceId': deviceId, 'deviceName': deviceName},
    );
    return PairCreateResult(
      spaceId: res['spaceId'] as String,
      token: res['token'] as String,
      codeInfo: PairCodeInfo(
        code: res['code'] as String,
        expiresAtMs: (res['expiresAtMs'] as num).toInt(),
      ),
      cursor: (res['cursor'] as num?)?.toInt() ?? 0,
    );
  }

  Future<PairJoinResult> joinPairSpace({
    required String code,
    required String deviceId,
    required String deviceName,
  }) async {
    final res = await _jsonRequest(
      'POST',
      _apiUri('/v1/pair/join'),
      auth: false,
      body: {
        'code': code.trim(),
        'deviceId': deviceId,
        'deviceName': deviceName,
      },
    );
    return PairJoinResult(
      spaceId: res['spaceId'] as String,
      token: res['token'] as String,
      cursor: (res['cursor'] as num?)?.toInt() ?? 0,
    );
  }

  Future<PairCodeInfo> requestPairCode() async {
    final res = await _jsonRequest('POST', _apiUri('/v1/pair/code'));
    return PairCodeInfo(
      code: res['code'] as String,
      expiresAtMs: (res['expiresAtMs'] as num).toInt(),
    );
  }

  Future<({int rev, int cursor, BoardDocument merged})> pushBoardMerged(
    BoardDocument doc, {
    required int baseRev,
  }) async {
    final res = await _jsonRequest(
      'PUT',
      _apiUri('/v1/boards/${Uri.encodeComponent(doc.id)}'),
      body: {'baseRev': baseRev, 'board': doc.toJson()},
      timeout: const Duration(seconds: 45),
    );
    final rev = (res['rev'] as num?)?.toInt() ?? doc.rev;
    final cursor = (res['cursor'] as num?)?.toInt() ?? 0;
    final mergedRaw = res['board'];
    final merged = mergedRaw is Map<String, dynamic>
        ? BoardDocument.fromJson(mergedRaw)
        : doc;
    return (rev: rev, cursor: cursor, merged: merged);
  }

  @override
  Future<int> pushBoard(BoardDocument doc, {required int baseRev}) async {
    final out = await pushBoardMerged(doc, baseRev: baseRev);
    return out.rev;
  }

  Future<int> deleteBoard(String boardId) async {
    final res = await _jsonRequest(
      'DELETE',
      _apiUri('/v1/boards/${Uri.encodeComponent(boardId)}'),
    );
    return (res['cursor'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<SyncChangeSet> pullUpdates({required int sinceCursor}) async {
    final res = await _jsonRequest(
      'GET',
      _apiUri('/v1/boards', {'since': '$sinceCursor'}),
      timeout: const Duration(seconds: 45),
    );
    final cursor = (res['cursor'] as num?)?.toInt() ?? sinceCursor;
    final rawBoards = res['boards'];
    final boards = rawBoards is List
        ? rawBoards
            .whereType<Map<String, dynamic>>()
            .map(BoardDocument.fromJson)
            .where((d) => d.id.isNotEmpty)
            .toList(growable: false)
        : const <BoardDocument>[];
    final rawDeleted = res['deletedBoardIds'];
    final deletedIds = rawDeleted is List
        ? rawDeleted.whereType<String>().toList(growable: false)
        : const <String>[];
    return SyncChangeSet(
      cursor: cursor,
      boards: boards,
      deletedBoardIds: deletedIds,
    );
  }

  static String _mimeForExt(String ext) => switch (ext.toLowerCase()) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        _ => 'image/png',
      };

  @override
  Future<String> uploadAsset(
    String assetHash,
    Uint8List bytes, {
    String ext = 'png',
  }) async {
    final safeExt = ext.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    final presign = await _jsonRequest(
      'POST',
      _apiUri('/v1/assets/presign'),
      body: {
        'assetHash': assetHash,
        'ext': finalExt,
        'size': bytes.length,
      },
    );
    if (presign['exists'] == true) {
      return assetHash;
    }
    final uploadUrl = presign['uploadUrl'] as String?;
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const SyncHttpException(500, 'missing uploadUrl');
    }
    final target = _resolveAssetUri(uploadUrl);
    final client = _newClient();
    try {
      final req = await client.putUrl(target).timeout(const Duration(seconds: 60));
      if (_isSameOriginServerUrl(target) && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      req.headers.set(HttpHeaders.contentTypeHeader, _mimeForExt(finalExt));
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close().timeout(const Duration(seconds: 60));
      await resp.drain<void>();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw SyncHttpException(resp.statusCode, 'asset upload failed');
      }
      return assetHash;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<Uint8List?> downloadAsset(
    String assetHash, {
    String ext = 'png',
  }) async {
    final safeExt = ext.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalExt = safeExt.isEmpty ? 'png' : safeExt;
    Map<String, dynamic> res;
    try {
      res = await _jsonRequest(
        'GET',
        _apiUri('/v1/assets/${Uri.encodeComponent(assetHash)}', {'ext': finalExt}),
      );
    } on SyncHttpException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
    final dlUrl = res['downloadUrl'] as String?;
    if (dlUrl == null || dlUrl.isEmpty) return null;
    final target = _resolveAssetUri(dlUrl);
    final client = _newClient();
    try {
      final req = await client.getUrl(target).timeout(const Duration(seconds: 60));
      if (_isSameOriginServerUrl(target) && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final resp = await req.close().timeout(const Duration(seconds: 60));
      if (resp.statusCode == 404) {
        await resp.drain<void>();
        return null;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        throw SyncHttpException(resp.statusCode, 'asset download failed');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 60))) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  Future<WebSocket> connectWebSocket() async {
    final base = Uri.parse('$serverUrl/v1/ws');
    final wsUri = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
    );
    return WebSocket.connect(
      wsUri.toString(),
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer $token',
      },
    ).timeout(const Duration(seconds: 12));
  }
}
