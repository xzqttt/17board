import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Bounded LRU memory cache of decoded [ui.Image] instances for canvas photos.
/// Prevents OOM on mobile devices with large multi-image boards.
class ImageCacheManager extends ChangeNotifier {
  ImageCacheManager({this.maxEntries = 32, this.maxEdgePx = 2048});

  final int maxEntries;
  final int maxEdgePx;

  final LinkedHashMap<String, ui.Image> _cache =
      LinkedHashMap<String, ui.Image>();
  final Set<String> _loading = <String>{};
  final Set<String> _failed = <String>{};
  final Map<String, Uint8List> _memoryBytes = <String, Uint8List>{};
  bool _disposed = false;

  ui.Image? getLoaded(String assetKey) {
    final existing = _cache.remove(assetKey);
    if (existing != null) {
      // Promote to most-recently-used.
      _cache[assetKey] = existing;
    }
    return existing;
  }

  void registerBytesForTest(String assetKey, Uint8List bytes) {
    _memoryBytes[assetKey] = bytes;
    _failed.remove(assetKey);
  }

  void clearFailed(String assetKey) {
    _failed.remove(assetKey);
  }

  void notifyImageAvailable([String? assetKey]) {
    if (_disposed) return;
    if (assetKey != null) {
      _failed.remove(assetKey);
    } else {
      _failed.clear();
    }
    notifyListeners();
  }

  void requestLoad(
    String assetKey,
    Future<Uint8List?> Function() loader,
  ) {
    if (_disposed ||
        assetKey.isEmpty ||
        _cache.containsKey(assetKey) ||
        _loading.contains(assetKey) ||
        _failed.contains(assetKey)) {
      return;
    }
    _loading.add(assetKey);
    unawaited(_loadInternal(assetKey, loader));
  }

  Future<void> _loadInternal(
    String assetKey,
    Future<Uint8List?> Function() loader,
  ) async {
    try {
      final bytes = _memoryBytes[assetKey] ?? await loader();
      if (_disposed || bytes == null || bytes.isEmpty) {
        _failed.add(assetKey);
        return;
      }
      final image = await decodeBoundedImage(bytes, maxEdgePx: maxEdgePx);
      if (_disposed) {
        image.dispose();
        return;
      }
      final previous = _cache.remove(assetKey);
      previous?.dispose();
      _cache[assetKey] = image;
      while (_cache.length > maxEntries) {
        final oldestKey = _cache.keys.first;
        _cache.remove(oldestKey)?.dispose();
      }
      notifyListeners();
    } catch (_) {
      _failed.add(assetKey);
    } finally {
      _loading.remove(assetKey);
    }
  }

  static Future<ui.Image> decodeBoundedImage(
    Uint8List bytes, {
    int maxEdgePx = 2048,
  }) async {
    final descriptor = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        descriptor,
        getTargetSize: (int intrinsicW, int intrinsicH) {
          final maxSide = intrinsicW > intrinsicH ? intrinsicW : intrinsicH;
          if (maxSide <= maxEdgePx) {
            return ui.TargetImageSize(width: intrinsicW, height: intrinsicH);
          }
          final ratio = maxEdgePx / maxSide;
          return ui.TargetImageSize(
            width: (intrinsicW * ratio).round().clamp(1, maxEdgePx),
            height: (intrinsicH * ratio).round().clamp(1, maxEdgePx),
          );
        },
      );
      try {
        final frame = await codec.getNextFrame();
        return frame.image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  }

  void disposeAll() {
    for (final image in _cache.values) {
      image.dispose();
    }
    _cache.clear();
    _loading.clear();
    _failed.clear();
    _memoryBytes.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    disposeAll();
    super.dispose();
  }
}
