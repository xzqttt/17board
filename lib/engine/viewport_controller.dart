import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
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
  Ticker? _ticker;

  Offset get pan => _pan;
  double get scale => _scale;
  bool get isAnimating => _ticker != null && _ticker!.isActive;

  BoardViewportData toData() => BoardViewportData(
        panX: _pan.dx,
        panY: _pan.dy,
        scale: _scale,
      );

  void loadFromData(BoardViewportData data) {
    stopAnimation();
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

  void stopAnimation() {
    _ticker?.stop();
    _ticker?.dispose();
    _ticker = null;
  }

  /// Smooth exponential-decay inertia pan for touch flick gestures.
  void flingPan(Offset velocityPxPerSec, TickerProvider vsync) {
    stopAnimation();
    final speed = velocityPxPerSec.distance;
    if (!speed.isFinite || speed < 140.0) return;
    final dir = velocityPxPerSec / speed;
    final clampedSpeed = math.min(speed, 4200.0);
    final sim = FrictionSimulation(0.06, 0.0, clampedSpeed);
    var lastPos = 0.0;
    _ticker = vsync.createTicker((elapsed) {
      final t = elapsed.inMicroseconds / 1e6;
      final currPos = sim.x(t);
      final delta = currPos - lastPos;
      lastPos = currPos;
      if (delta.abs() > 0.05) {
        _pan += dir * delta;
        notifyListeners();
      }
      if (sim.isDone(t) || sim.dx(t).abs() < 12.0) {
        stopAnimation();
      }
    });
    _ticker!.start();
  }

  /// Smoothly animates pan and scale to the target state.
  void animateTo(
    Offset targetPan,
    double targetScale,
    TickerProvider vsync, {
    Duration duration = const Duration(milliseconds: 280),
  }) {
    stopAnimation();
    final startPan = _pan;
    final startScale = _scale;
    final clampedScale = targetScale.clamp(minScale, maxScale);
    final totalUs = math.max(1, duration.inMicroseconds);
    _ticker = vsync.createTicker((elapsed) {
      final rawT = (elapsed.inMicroseconds / totalUs).clamp(0.0, 1.0);
      final t = 1.0 - math.pow(1.0 - rawT, 3).toDouble();
      _pan = Offset.lerp(startPan, targetPan, t)!;
      _scale = startScale + (clampedScale - startScale) * t;
      notifyListeners();
      if (rawT >= 1.0) {
        _pan = targetPan;
        _scale = clampedScale;
        stopAnimation();
        notifyListeners();
      }
    });
    _ticker!.start();
  }

  void zoomAtWithSnap(
    Offset screenFocal,
    double newScale, {
    bool snapTo100 = true,
  }) {
    var target = newScale;
    if (snapTo100 && (target - 1.0).abs() <= 0.03) {
      target = 1.0;
    }
    zoomAt(screenFocal, target);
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

  @override
  void dispose() {
    stopAnimation();
    super.dispose();
  }
}
