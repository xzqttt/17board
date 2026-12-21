import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../models/board.dart';

class ViewportController extends ChangeNotifier {
  ViewportController({
    Offset pan = Offset.zero,
    double scale = 1.0,
    // ignore: prefer_initializing_formals
  })  : _pan = pan,
        _scale = scale.clamp(minScale, maxScale);

  static const double minScale = 0.15;
  static const double maxScale = 8.0;

  Offset _pan;
  double _scale;

  Offset get pan => _pan;
  double get scale => _scale;

  BoardViewportData toData() => BoardViewportData(
        panX: _pan.dx,
        panY: _pan.dy,
        scale: _scale,
      );

  void loadFromData(BoardViewportData data) {
    final nextPan = Offset(
      data.panX.isFinite ? data.panX : 0.0,
      data.panY.isFinite ? data.panY : 0.0,
    );
    final nextScale = data.scale.isFinite
        ? data.scale.clamp(minScale, maxScale)
        : 1.0;
    if (nextPan == _pan && nextScale == _scale) return;
    _pan = nextPan;
    _scale = nextScale;
    notifyListeners();
  }

  Offset screenToWorld(Offset screenPoint) => (screenPoint - _pan) / _scale;

  Offset worldToScreen(Offset worldPoint) => worldPoint * _scale + _pan;

  Rect visibleWorldRect(Size viewportSize) {
    final topLeft = screenToWorld(Offset.zero);
    final bottomRight = screenToWorld(
      Offset(viewportSize.width, viewportSize.height),
    );
    return Rect.fromPoints(topLeft, bottomRight);
  }

  void panBy(Offset screenDelta) {
    if (!screenDelta.dx.isFinite || !screenDelta.dy.isFinite) return;
    if (screenDelta == Offset.zero) return;
    _pan += screenDelta;
    notifyListeners();
  }

  /// Zooms smoothly keeping [screenFocal] anchored to the same world point.
  void zoomAt(Offset screenFocal, double newScale) {
    if (!newScale.isFinite) return;
    final clamped = newScale.clamp(minScale, maxScale);
    if ((clamped - _scale).abs() < 1e-6) return;
    final worldAnchor = screenToWorld(screenFocal);
    _scale = clamped;
    _pan = screenFocal - worldAnchor * _scale;
    notifyListeners();
  }

  void zoomByFactor(Offset screenFocal, double factor) {
    if (!factor.isFinite || factor <= 0) return;
    zoomAt(screenFocal, _scale * factor);
  }

  void resetTo100() {
    if (_pan == Offset.zero && (_scale - 1.0).abs() < 1e-6) return;
    _pan = Offset.zero;
    _scale = 1.0;
    notifyListeners();
  }

  void fitToRect(
    Rect worldBounds,
    Size viewportSize, {
    double padding = 64.0,
  }) {
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return;
    if (worldBounds.isEmpty) {
      resetTo100();
      return;
    }
    final availW = math.max(1.0, viewportSize.width - padding * 2);
    final availH = math.max(1.0, viewportSize.height - padding * 2);
    final contentW = math.max(1.0, worldBounds.width);
    final contentH = math.max(1.0, worldBounds.height);
    final nextScale =
        math.min(availW / contentW, availH / contentH).clamp(minScale, 2.5);
    final center = worldBounds.center;
    final screenCenter = Offset(viewportSize.width * 0.5, viewportSize.height * 0.5);
    _scale = nextScale;
    _pan = screenCenter - center * _scale;
    notifyListeners();
  }
}
