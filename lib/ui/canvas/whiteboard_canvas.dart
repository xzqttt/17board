import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/shape_recognizer.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board_item.dart';
import '../../models/device_role.dart';
import '../../models/ruler_state.dart';
import '../../models/stroke.dart';
import '../../storage/board_repository.dart';
import '../../storage/image_cache_manager.dart';
import 'canvas_painters.dart';
import 'selection_overlay.dart';

class WhiteboardCanvas extends StatefulWidget {
  const WhiteboardCanvas({
    super.key,
    required this.controller,
    required this.viewport,
    required this.spacePressed,
    this.deviceRole = DeviceRole.tablet,
    this.imageCache,
    this.repository,
    this.onBeforeInteract,
    this.onContextMenu,
  });

  final BoardController controller;
  final ViewportController viewport;
  final bool spacePressed;
  final DeviceRole deviceRole;
  final ImageCacheManager? imageCache;
  final BoardRepository? repository;
  final VoidCallback? onBeforeInteract;
  final void Function(Offset globalPosition, Offset worldPosition)? onContextMenu;

  @override
  State<WhiteboardCanvas> createState() => _WhiteboardCanvasState();
}

enum _MouseMode { none, pan, draw, erase, lasso, marquee, moveItem, connector, rulerBody, rulerRotate }

class _WhiteboardCanvasState extends State<WhiteboardCanvas>
    with SingleTickerProviderStateMixin {
  static const int _provisionalWindowMs = 120;
  static const double _provisionalMoveThreshold = 14.0;
  static const double _palmRadiusThreshold = 26.0;
  static const double _multiTapMoveThreshold = 12.0;
  static const int _multiTapMaxDurationMs = 260;
  static const int _holdShapeDelayMs = 420;
  static const double _doubleTapMaxMs = 340.0;
  static const double _doubleTapMaxDist = 18.0;

  // Stylus state.
  int? _activeStylusPointer;
  bool _stylusTempEraser = false;

  // Mouse / trackpad drag state.
  int? _activeMousePointer;
  _MouseMode _mouseMode = _MouseMode.none;
  Offset _lastMousePos = Offset.zero;
  Offset _mouseDownScreen = Offset.zero;
  Offset _mouseDownWorld = Offset.zero;
  bool _mouseWasSecondaryClick = false;
  bool _mouseMovedBeyondSlop = false;

  // Double-tap tracking (works reliably across Raw Listener mouse & touch).
  int _lastTapUpMs = 0;
  Offset _lastTapUpScreen = Offset.zero;

  // Touch state.
  final Map<int, Offset> _touchPositions = <int, Offset>{};
  final Map<int, Offset> _touchDownPositions = <int, Offset>{};
  int? _touchCycleStartMs;
  int _touchMaxCount = 0;
  bool _touchMoved = false;
  bool _isPinchPanning = false;
  Offset? _lastPinchFocal;
  double? _lastPinchSpan;
  VelocityTracker? _panVelocityTracker;

  // Provisional single-finger touch stroke.
  int? _provisionalTouchPointer;
  Timer? _provisionalTimer;
  int? _activeTouchStrokePointer;
  bool _isTouchErasing = false;
  bool _isTouchLassoing = false;
  bool _isTouchDraggingRulerBody = false;
  bool _isTouchRotatingRuler = false;

  // Hold-to-Shape timer.
  Timer? _holdShapeTimer;
  Offset _holdAnchorScreen = Offset.zero;

  // Ruler drag state.
  Offset _rulerStartCenter = Offset.zero;
  double _rulerStartAngle = 0.0;
  Offset _rulerDragStartWorld = Offset.zero;

  // Trackpad pan-zoom gesture state.
  double _panZoomBaseScale = 1.0;
  Offset _lastPanZoomPan = Offset.zero;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  @override
  void dispose() {
    _provisionalTimer?.cancel();
    _holdShapeTimer?.cancel();
    super.dispose();
  }

  void _cancelHoldShapeTimer() {
    _holdShapeTimer?.cancel();
    _holdShapeTimer = null;
  }

  void _restartHoldShapeTimer(Offset localScreenPos) {
    _holdShapeTimer?.cancel();
    if (!_c.isPenToolActive) return;
    _holdAnchorScreen = localScreenPos;
    _holdShapeTimer = Timer(
      const Duration(milliseconds: _holdShapeDelayMs),
      _tryTriggerHoldToShape,
    );
  }

  void _tryTriggerHoldToShape() {
    final active = _c.activeStroke.value;
    if (active == null || active.points.length < 5) return;
    final recognized = ShapeRecognizer.recognize(
      active.points,
      scale: _vp.scale,
    );
    if (recognized != null) {
      HapticFeedback.selectionClick();
      _c.snappedShapePreview.value = recognized;
    }
  }

  StrokePoint _makePoint(PointerEvent event, {double fallbackPressure = 0.5}) {
    var world = _vp.screenToWorld(event.localPosition);
    final ruler = _c.rulerState.value;
    if (ruler.visible && _c.isPenToolActive) {
      final projected = ruler.projectPointToEdge(
        world,
        snapThreshold: 18.0 / _vp.scale.clamp(0.4, 2.5),
      );
      if (projected != null) {
        world = projected;
      }
    }
    final isStylus = event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    double pressure = fallbackPressure;
    if (isStylus) {
      final minP = event.pressureMin;
      final maxP = event.pressureMax;
      if (maxP > minP && event.pressure >= minP) {
        pressure = ((event.pressure - minP) / (maxP - minP)).clamp(0.02, 1.0);
      } else {
        pressure = event.pressure.clamp(0.02, 1.0);
      }
    }
    final tilt = isStylus ? event.tilt.clamp(0.0, 2.0) : 0.0;
    return StrokePoint(
      x: world.dx,
      y: world.dy,
      pressure: pressure,
      tilt: tilt,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    _vp.stopAnimation();
    widget.onBeforeInteract?.call();

    final kind = event.kind;
    if (kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus) {
      _handleStylusDown(event);
      return;
    }
    if (kind == PointerDeviceKind.touch) {
      _handleTouchDown(event);
      return;
    }
    _handleMouseDown(event);
  }

  void _onPointerMove(PointerMoveEvent event) {
    final kind = event.kind;
    if (kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus) {
      _handleStylusMove(event);
      return;
    }
    if (kind == PointerDeviceKind.touch) {
      _handleTouchMove(event);
      return;
    }
    _handleMouseMove(event);
  }

  void _onPointerUp(PointerUpEvent event) {
    final kind = event.kind;
    if (kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus) {
      _handleStylusUp(event);
      return;
    }
    if (kind == PointerDeviceKind.touch) {
      _handleTouchUp(event, cancelled: false);
      return;
    }
    _handleMouseUp(event, cancelled: false);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    final kind = event.kind;
    if (kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus) {
      _handleStylusCancel(event);
      return;
    }
    if (kind == PointerDeviceKind.touch) {
      _handleTouchUp(event, cancelled: true);
      return;
    }
    _handleMouseUp(event, cancelled: true);
  }

  void _checkDoubleTapOpenOrCreate(Offset localScreen) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final dt = nowMs - _lastTapUpMs;
    final dist = (localScreen - _lastTapUpScreen).distance;
    if (dt <= _doubleTapMaxMs && dist <= _doubleTapMaxDist) {
      _lastTapUpMs = 0;
      final world = _vp.screenToWorld(localScreen);
      final hit = _c.hitTestTopItem(
        world,
        tolerance: 8.0 / _vp.scale.clamp(0.4, 2.5),
      );
      if (hit != null && hit is! ImageItem && !hit.locked) {
        _c.beginEditingItem(hit.id);
      } else if (hit == null &&
          (_c.activeTool == CanvasTool.select || _c.activeTool == CanvasTool.text)) {
        _c.addTextItem(world, centerAtPosition: true, startEditing: true);
      }
    } else {
      _lastTapUpMs = nowMs;
      _lastTapUpScreen = localScreen;
    }
  }

  bool _placeActiveInsertTool(Offset worldPos) {
    switch (_c.activeTool) {
      case CanvasTool.stickyNote:
        _c.addStickyNote(worldPos, startEditing: true);
        _c.selectTool(CanvasTool.select);
        return true;
      case CanvasTool.text:
        _c.addTextItem(worldPos, centerAtPosition: true, startEditing: true);
        _c.selectTool(CanvasTool.select);
        return true;
      case CanvasTool.shape:
        _c.addShape(_c.activeShapeKind, worldPos);
        _c.selectTool(CanvasTool.select);
        return true;
      default:
        return false;
    }
  }

  // ---- Stylus ----

  void _handleStylusDown(PointerDownEvent event) {
    _c.onStylusDetected();
    if (_provisionalTouchPointer != null) {
      _cancelProvisionalTouch();
    }
    _activeStylusPointer = event.pointer;
    final inverted = event.kind == PointerDeviceKind.invertedStylus;
    final sideBtn = (event.buttons & kSecondaryStylusButton) != 0;
    _stylusTempEraser = inverted || sideBtn;

    final world = _vp.screenToWorld(event.localPosition);
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.beginEraserDrag(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.beginLasso(world);
    } else if (_c.activeTool == CanvasTool.select ||
        _c.activeTool == CanvasTool.hand) {
      // Allow immediate selection/hand with stylus when explicitly chosen.
      _c.selectItemAt(world);
    } else if (_placeActiveInsertTool(world)) {
      _activeStylusPointer = null;
    } else {
      _c.beginStroke(_makePoint(event));
      _restartHoldShapeTimer(event.localPosition);
    }
  }

  void _handleStylusMove(PointerMoveEvent event) {
    if (event.pointer != _activeStylusPointer) return;
    final world = _vp.screenToWorld(event.localPosition);
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.applyEraserAt(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.appendLassoPoint(world);
    } else if (_c.isPenToolActive) {
      if ((event.localPosition - _holdAnchorScreen).distance > 8.0) {
        _restartHoldShapeTimer(event.localPosition);
      }
      _c.appendStrokePoint(_makePoint(event));
    }
  }

  void _handleStylusUp(PointerUpEvent event) {
    _cancelHoldShapeTimer();
    if (event.pointer != _activeStylusPointer) return;
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.endEraserDrag();
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.endLasso();
    } else if (_c.isPenToolActive) {
      _c.commitActiveStroke();
    }
    _activeStylusPointer = null;
    _stylusTempEraser = false;
  }

  void _handleStylusCancel(PointerCancelEvent event) {
    _cancelHoldShapeTimer();
    if (event.pointer != _activeStylusPointer) return;
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.endEraserDrag();
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.lassoPoints.value = const [];
      _c.isActivelyDrawing.value = false;
    } else {
      _c.cancelActiveStroke();
    }
    _activeStylusPointer = null;
    _stylusTempEraser = false;
  }

  // ---- Touch (Browse / Hand inertia + Palm rejection + Anti-dot pinch) ----

  void _handleTouchDown(PointerDownEvent event) {
    final largeContact = event.radiusMajor > _palmRadiusThreshold;
    if (largeContact && (_activeStylusPointer != null || _c.stylusOnlyMode)) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_touchPositions.isEmpty) {
      _touchCycleStartMs = nowMs;
      _touchMaxCount = 0;
      _touchMoved = false;
    }
    _touchPositions[event.pointer] = event.localPosition;
    _touchDownPositions[event.pointer] = event.localPosition;
    _touchMaxCount = math.max(_touchMaxCount, _touchPositions.length);

    if (_activeStylusPointer != null) return;

    // Two or more fingers -> pinch/pan (cancel provisional stroke).
    if (_touchPositions.length >= 2) {
      _cancelHoldShapeTimer();
      if (_provisionalTouchPointer != null) {
        _cancelProvisionalTouch();
      } else if (_activeTouchStrokePointer != null) {
        final elapsed = nowMs - (_touchCycleStartMs ?? nowMs);
        if (elapsed < 220) {
          _c.cancelActiveStroke();
          _activeTouchStrokePointer = null;
        }
      }
      if (_isTouchErasing) {
        _c.endEraserDrag();
        _isTouchErasing = false;
      }
      if (_isTouchLassoing) {
        _c.lassoPoints.value = const [];
        _c.isActivelyDrawing.value = false;
        _isTouchLassoing = false;
      }
      _beginPinchPan();
      return;
    }

    final world = _vp.screenToWorld(event.localPosition);

    // Virtual ruler touch drag/rotate.
    final ruler = _c.rulerState.value;
    if (ruler.visible && ruler.hitTestBody(world)) {
      _rulerDragStartWorld = world;
      _rulerStartCenter = ruler.center;
      _rulerStartAngle = ruler.angleRad;
      if (ruler.hitTestHandle(world, 18.0 / _vp.scale.clamp(0.4, 2.5))) {
        _isTouchRotatingRuler = true;
      } else {
        _isTouchDraggingRulerBody = true;
      }
      return;
    }

    // Browse / Hand mode or Stylus-only mode -> smooth inertia pan.
    if (_c.stylusOnlyMode || _c.activeTool == CanvasTool.hand) {
      _isPinchPanning = true;
      _lastPinchFocal = event.localPosition;
      _lastPinchSpan = null;
      _panVelocityTracker = VelocityTracker.withKind(PointerDeviceKind.touch)
        ..addPosition(event.timeStamp, event.localPosition);
      return;
    }

    // Insert tools.
    if (_placeActiveInsertTool(world)) {
      return;
    }

    if (_c.activeTool == CanvasTool.select) {
      _c.selectItemAt(world);
      _isPinchPanning = true;
      _lastPinchFocal = event.localPosition;
      _lastPinchSpan = null;
      return;
    }

    if (_c.activeTool == CanvasTool.eraser) {
      _isTouchErasing = true;
      _activeTouchStrokePointer = event.pointer;
      _c.beginEraserDrag(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _isTouchLassoing = true;
      _activeTouchStrokePointer = event.pointer;
      _c.beginLasso(world);
    } else if (_c.activeTool == CanvasTool.connector) {
      final anchor = _c.findNearestAnchor(world, radius: 32.0 / _vp.scale.clamp(0.4, 2.5));
      _c.activeConnectorDraft.value = (
        start: anchor?.point ?? world,
        end: world,
        startItemId: anchor?.itemId,
        startAnchor: anchor?.side,
        targetItemId: null,
        targetAnchor: null,
      );
      _activeTouchStrokePointer = event.pointer;
    } else {
      _provisionalTouchPointer = event.pointer;
      _c.beginStroke(_makePoint(event), provisional: true);
      _provisionalTimer?.cancel();
      _provisionalTimer = Timer(
        const Duration(milliseconds: _provisionalWindowMs),
        _promoteProvisionalTouch,
      );
      _restartHoldShapeTimer(event.localPosition);
    }
  }

  void _promoteProvisionalTouch() {
    _provisionalTimer?.cancel();
    _provisionalTimer = null;
    if (_provisionalTouchPointer == null) return;
    _activeTouchStrokePointer = _provisionalTouchPointer;
    _provisionalTouchPointer = null;
    _c.promoteProvisionalStroke();
  }

  void _cancelProvisionalTouch() {
    _provisionalTimer?.cancel();
    _provisionalTimer = null;
    _provisionalTouchPointer = null;
    _c.cancelActiveStroke();
  }

  void _beginPinchPan() {
    _isPinchPanning = true;
    _panVelocityTracker = null;
    final pts = _touchPositions.values.toList(growable: false);
    if (pts.length >= 2) {
      _lastPinchFocal = (pts[0] + pts[1]) * 0.5;
      _lastPinchSpan = (pts[1] - pts[0]).distance;
    } else if (pts.isNotEmpty) {
      _lastPinchFocal = pts.first;
      _lastPinchSpan = null;
    }
  }

  void _handleTouchMove(PointerMoveEvent event) {
    if (!_touchPositions.containsKey(event.pointer)) return;
    _touchPositions[event.pointer] = event.localPosition;
    final downPos = _touchDownPositions[event.pointer];
    if (downPos != null &&
        (event.localPosition - downPos).distance > _multiTapMoveThreshold) {
      _touchMoved = true;
    }

    if (_isTouchDraggingRulerBody || _isTouchRotatingRuler) {
      final world = _vp.screenToWorld(event.localPosition);
      final ruler = _c.rulerState.value;
      if (_isTouchDraggingRulerBody) {
        _c.updateRuler(ruler.copyWith(center: _rulerStartCenter + (world - _rulerDragStartWorld)));
      } else {
        final a0 = math.atan2(_rulerDragStartWorld.dy - ruler.center.dy, _rulerDragStartWorld.dx - ruler.center.dx);
        final a1 = math.atan2(world.dy - ruler.center.dy, world.dx - ruler.center.dx);
        _c.updateRuler(ruler.copyWith(angleRad: RulerState.snapAngle(_rulerStartAngle + (a1 - a0))));
      }
      return;
    }

    if (_isPinchPanning) {
      final pts = _touchPositions.values.toList(growable: false);
      if (pts.length >= 2) {
        final focal = (pts[0] + pts[1]) * 0.5;
        final span = (pts[1] - pts[0]).distance;
        if (_lastPinchFocal != null) {
          _vp.panBy(focal - _lastPinchFocal!);
        }
        if (_lastPinchSpan != null && _lastPinchSpan! > 8.0 && span > 8.0) {
          _vp.zoomByFactor(focal, span / _lastPinchSpan!);
        }
        _lastPinchFocal = focal;
        _lastPinchSpan = span;
      } else if (pts.length == 1 && _lastPinchFocal != null) {
        _vp.panBy(pts[0] - _lastPinchFocal!);
        _lastPinchFocal = pts[0];
        _lastPinchSpan = null;
        _panVelocityTracker?.addPosition(event.timeStamp, event.localPosition);
      }
      return;
    }

    if (event.pointer == _provisionalTouchPointer) {
      final start = _touchDownPositions[event.pointer];
      if (start != null &&
          (event.localPosition - start).distance >= _provisionalMoveThreshold) {
        _promoteProvisionalTouch();
      }
      if ((event.localPosition - _holdAnchorScreen).distance > 8.0) {
        _restartHoldShapeTimer(event.localPosition);
      }
      _c.appendStrokePoint(_makePoint(event));
      return;
    }

    if (event.pointer == _activeTouchStrokePointer) {
      final world = _vp.screenToWorld(event.localPosition);
      if (_isTouchErasing) {
        _c.applyEraserAt(world);
      } else if (_isTouchLassoing) {
        _c.appendLassoPoint(world);
      } else if (_c.activeConnectorDraft.value != null) {
        final draft = _c.activeConnectorDraft.value!;
        final target = _c.findNearestAnchor(
          world,
          radius: 36.0 / _vp.scale.clamp(0.4, 2.5),
          excludeItemId: draft.startItemId,
        );
        _c.activeConnectorDraft.value = (
          start: draft.start,
          end: target?.point ?? world,
          startItemId: draft.startItemId,
          startAnchor: draft.startAnchor,
          targetItemId: target?.itemId,
          targetAnchor: target?.side,
        );
      } else {
        if ((event.localPosition - _holdAnchorScreen).distance > 8.0) {
          _restartHoldShapeTimer(event.localPosition);
        }
        _c.appendStrokePoint(_makePoint(event));
      }
    }
  }

  void _handleTouchUp(PointerEvent event, {required bool cancelled}) {
    if (!_touchPositions.containsKey(event.pointer)) return;
    _cancelHoldShapeTimer();
    _touchPositions.remove(event.pointer);
    _touchDownPositions.remove(event.pointer);

    if (_isTouchDraggingRulerBody || _isTouchRotatingRuler) {
      _isTouchDraggingRulerBody = false;
      _isTouchRotatingRuler = false;
      return;
    }

    if (event.pointer == _provisionalTouchPointer) {
      _provisionalTimer?.cancel();
      _provisionalTimer = null;
      _provisionalTouchPointer = null;
      if (cancelled || _touchMaxCount >= 2) {
        _c.cancelActiveStroke();
      } else {
        _c.commitActiveStroke();
      }
    } else if (event.pointer == _activeTouchStrokePointer) {
      if (_isTouchErasing) {
        _c.endEraserDrag();
        _isTouchErasing = false;
      } else if (_isTouchLassoing) {
        if (cancelled) {
          _c.lassoPoints.value = const [];
          _c.isActivelyDrawing.value = false;
        } else {
          _c.endLasso();
        }
        _isTouchLassoing = false;
      } else if (_c.activeConnectorDraft.value != null) {
        final draft = _c.activeConnectorDraft.value!;
        _c.activeConnectorDraft.value = null;
        if (!cancelled && (draft.end - draft.start).distance > 14.0) {
          _c.addConnector(
            start: draft.start,
            end: draft.end,
            startItemId: draft.startItemId,
            startAnchor: draft.startAnchor,
            endItemId: draft.targetItemId,
            endAnchor: draft.targetAnchor,
          );
          _c.selectTool(CanvasTool.select);
        }
      } else {
        if (cancelled) {
          _c.cancelActiveStroke();
        } else {
          _c.commitActiveStroke();
        }
      }
      _activeTouchStrokePointer = null;
    }

    if (_touchPositions.isEmpty) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final duration = nowMs - (_touchCycleStartMs ?? nowMs);
      if (!cancelled && !_touchMoved) {
        if (_touchMaxCount == 2 && duration <= _multiTapMaxDurationMs) {
          if (_c.undo()) {
            HapticFeedback.lightImpact();
            _c.showToast('已撤销', duration: const Duration(milliseconds: 900));
          }
        } else if (_touchMaxCount == 3 && duration <= _multiTapMaxDurationMs) {
          if (_c.redo()) {
            HapticFeedback.lightImpact();
            _c.showToast('已重做', duration: const Duration(milliseconds: 900));
          }
        } else if (_touchMaxCount == 1 &&
            (_c.activeTool == CanvasTool.hand ||
                _c.activeTool == CanvasTool.select)) {
          final world = _vp.screenToWorld(event.localPosition);
          _c.selectItemAt(world);
          _checkDoubleTapOpenOrCreate(event.localPosition);
        }
      } else if (!cancelled && _isPinchPanning && _touchMaxCount == 1 && _panVelocityTracker != null) {
        final velocity = _panVelocityTracker!.getVelocity().pixelsPerSecond;
        _vp.flingPan(velocity, this);
      }
      _panVelocityTracker = null;
      _isPinchPanning = false;
      _lastPinchFocal = null;
      _lastPinchSpan = null;
      _touchCycleStartMs = null;
      _touchMaxCount = 0;
      _touchMoved = false;
    } else if (_isPinchPanning) {
      _beginPinchPan();
    }
  }

  // ---- Desktop mouse / trackpad ----

  void _handleMouseDown(PointerDownEvent event) {
    _activeMousePointer = event.pointer;
    _lastMousePos = event.localPosition;
    _mouseDownScreen = event.localPosition;
    final world = _vp.screenToWorld(event.localPosition);
    _mouseDownWorld = world;
    _mouseMovedBeyondSlop = false;
    _mouseWasSecondaryClick = (event.buttons & kSecondaryMouseButton) != 0;

    final panButton = _mouseWasSecondaryClick ||
        (event.buttons & kMiddleMouseButton) != 0;
    if (widget.spacePressed || panButton || _c.activeTool == CanvasTool.hand) {
      setState(() => _mouseMode = _MouseMode.pan);
      return;
    }

    // Virtual ruler drag/rotate.
    final ruler = _c.rulerState.value;
    if (ruler.visible && ruler.hitTestBody(world)) {
      _rulerDragStartWorld = world;
      _rulerStartCenter = ruler.center;
      _rulerStartAngle = ruler.angleRad;
      _mouseMode = ruler.hitTestHandle(world, 18.0 / _vp.scale.clamp(0.4, 2.5))
          ? _MouseMode.rulerRotate
          : _MouseMode.rulerBody;
      return;
    }

    if (_placeActiveInsertTool(world)) {
      _mouseMode = _MouseMode.none;
      _activeMousePointer = null;
      return;
    }

    switch (_c.activeTool) {
      case CanvasTool.eraser:
        _mouseMode = _MouseMode.erase;
        _c.beginEraserDrag(world);
      case CanvasTool.lasso:
        _mouseMode = _MouseMode.lasso;
        _c.beginLasso(world);
      case CanvasTool.connector:
        final anchor = _c.findNearestAnchor(world, radius: 32.0 / _vp.scale.clamp(0.4, 2.5));
        _c.activeConnectorDraft.value = (
          start: anchor?.point ?? world,
          end: world,
          startItemId: anchor?.itemId,
          startAnchor: anchor?.side,
          targetItemId: null,
          targetAnchor: null,
        );
        _mouseMode = _MouseMode.connector;
      case CanvasTool.select:
        final additive = HardwareKeyboard.instance.isShiftPressed;
        final hit = _c.hitTestTopItem(
          world,
          tolerance: 8.0 / _vp.scale.clamp(0.4, 2.5),
        );
        if (hit != null) {
          if (!_c.selectedItemIds.contains(hit.id)) {
            _c.selectItemAt(world, additive: additive);
          } else if (additive) {
            _c.selectItemAt(world, additive: true);
          }
          if (!hit.locked && _c.selectedItemIds.contains(hit.id)) {
            _mouseMode = _MouseMode.moveItem;
            _c.beginSelectionTransform();
          } else {
            _mouseMode = _MouseMode.none;
          }
        } else {
          if (!additive) _c.clearSelection();
          _mouseMode = _MouseMode.marquee;
          _c.marqueeRectWorld.value = Rect.fromPoints(world, world);
        }
      case CanvasTool.pen:
      case CanvasTool.marker:
      case CanvasTool.highlighter:
      case CanvasTool.pencil:
        _mouseMode = _MouseMode.draw;
        _c.beginStroke(_makePoint(event));
        _restartHoldShapeTimer(event.localPosition);
      case CanvasTool.hand:
      case CanvasTool.stickyNote:
      case CanvasTool.text:
      case CanvasTool.shape:
        _mouseMode = _MouseMode.none;
    }
  }

  void _handleMouseMove(PointerMoveEvent event) {
    if (event.pointer != _activeMousePointer) return;
    if ((event.localPosition - _mouseDownScreen).distance > 5.0) {
      _mouseMovedBeyondSlop = true;
    }
    final world = _vp.screenToWorld(event.localPosition);

    switch (_mouseMode) {
      case _MouseMode.pan:
        _vp.panBy(event.localPosition - _lastMousePos);
      case _MouseMode.rulerBody:
        final ruler = _c.rulerState.value;
        _c.updateRuler(
          ruler.copyWith(center: _rulerStartCenter + (world - _rulerDragStartWorld)),
        );
      case _MouseMode.rulerRotate:
        final ruler = _c.rulerState.value;
        final a0 = math.atan2(
          _rulerDragStartWorld.dy - ruler.center.dy,
          _rulerDragStartWorld.dx - ruler.center.dx,
        );
        final a1 = math.atan2(world.dy - ruler.center.dy, world.dx - ruler.center.dx);
        _c.updateRuler(
          ruler.copyWith(angleRad: RulerState.snapAngle(_rulerStartAngle + (a1 - a0))),
        );
      case _MouseMode.erase:
        _c.applyEraserAt(world);
      case _MouseMode.lasso:
        _c.appendLassoPoint(world);
      case _MouseMode.marquee:
        _c.marqueeRectWorld.value = Rect.fromPoints(_mouseDownWorld, world);
      case _MouseMode.moveItem:
        final vpRect = _vp.visibleWorldRect(MediaQuery.sizeOf(context));
        _c.updateSelectionTransform(
          delta: world - _mouseDownWorld,
          enableSnap: true,
          viewportWorldRect: vpRect,
        );
      case _MouseMode.connector:
        final draft = _c.activeConnectorDraft.value;
        if (draft != null) {
          final target = _c.findNearestAnchor(
            world,
            radius: 36.0 / _vp.scale.clamp(0.4, 2.5),
            excludeItemId: draft.startItemId,
          );
          _c.activeConnectorDraft.value = (
            start: draft.start,
            end: target?.point ?? world,
            startItemId: draft.startItemId,
            startAnchor: draft.startAnchor,
            targetItemId: target?.itemId,
            targetAnchor: target?.side,
          );
        }
      case _MouseMode.draw:
        if ((event.localPosition - _holdAnchorScreen).distance > 8.0) {
          _restartHoldShapeTimer(event.localPosition);
        }
        _c.appendStrokePoint(_makePoint(event));
      case _MouseMode.none:
        break;
    }
    _lastMousePos = event.localPosition;
  }

  void _handleMouseUp(PointerEvent event, {required bool cancelled}) {
    if (event.pointer != _activeMousePointer) return;
    _cancelHoldShapeTimer();
    final mode = _mouseMode;
    final wasSecondaryClick = _mouseWasSecondaryClick && !_mouseMovedBeyondSlop;
    _activeMousePointer = null;
    _mouseWasSecondaryClick = false;
    setState(() => _mouseMode = _MouseMode.none);

    if (wasSecondaryClick && !cancelled) {
      final world = _vp.screenToWorld(event.localPosition);
      widget.onContextMenu?.call(event.position, world);
      return;
    }

    switch (mode) {
      case _MouseMode.pan:
        if (!cancelled && !_mouseMovedBeyondSlop && _c.activeTool == CanvasTool.hand) {
          _c.selectItemAt(_vp.screenToWorld(event.localPosition));
          _checkDoubleTapOpenOrCreate(event.localPosition);
        }
      case _MouseMode.erase:
        _c.endEraserDrag();
      case _MouseMode.lasso:
        if (cancelled) {
          _c.lassoPoints.value = const [];
          _c.isActivelyDrawing.value = false;
        } else {
          _c.endLasso();
        }
      case _MouseMode.marquee:
        final rect = _c.marqueeRectWorld.value;
        _c.marqueeRectWorld.value = null;
        if (!cancelled && rect != null && (rect.width > 4 || rect.height > 4)) {
          _c.selectByMarquee(
            rect,
            additive: HardwareKeyboard.instance.isShiftPressed,
          );
        } else if (!cancelled && !_mouseMovedBeyondSlop) {
          _checkDoubleTapOpenOrCreate(event.localPosition);
        }
      case _MouseMode.moveItem:
        _c.endSelectionTransform();
        if (!cancelled && !_mouseMovedBeyondSlop) {
          _checkDoubleTapOpenOrCreate(event.localPosition);
        }
      case _MouseMode.connector:
        final draft = _c.activeConnectorDraft.value;
        _c.activeConnectorDraft.value = null;
        if (!cancelled && draft != null && (draft.end - draft.start).distance > 14.0) {
          _c.addConnector(
            start: draft.start,
            end: draft.end,
            startItemId: draft.startItemId,
            startAnchor: draft.startAnchor,
            endItemId: draft.targetItemId,
            endAnchor: draft.targetAnchor,
          );
          _c.selectTool(CanvasTool.select);
        }
      case _MouseMode.draw:
        if (cancelled) {
          _c.cancelActiveStroke();
        } else {
          _c.commitActiveStroke();
        }
      case _MouseMode.rulerBody:
      case _MouseMode.rulerRotate:
      case _MouseMode.none:
        break;
    }
  }

  void _onPointerHover(PointerHoverEvent event) {
    final world = _vp.screenToWorld(event.localPosition);
    if (_c.activeTool == CanvasTool.eraser && _activeStylusPointer == null) {
      _c.eraserCursorWorld.value = world;
      _c.hoverCursorWorld.value = null;
    } else if (_c.isPenToolActive) {
      _c.hoverCursorWorld.value = world;
    } else {
      _c.hoverCursorWorld.value = null;
    }
  }

  void _onPointerExit(PointerExitEvent event) {
    if (_activeMousePointer == null && _activeStylusPointer == null) {
      _c.eraserCursorWorld.value = null;
      _c.hoverCursorWorld.value = null;
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    _vp.stopAnimation();
    if (event is PointerScrollEvent) {
      final dy = event.scrollDelta.dy;
      final dx = event.scrollDelta.dx;
      final keys = HardwareKeyboard.instance;
      final zoomMod = keys.isMetaPressed || keys.isControlPressed;
      if (zoomMod || event.kind == PointerDeviceKind.mouse) {
        final factor = math.exp(-dy * 0.0022);
        _vp.zoomAtWithSnap(event.localPosition, _vp.scale * factor);
      } else {
        _vp.panBy(Offset(-dx, -dy));
      }
    } else if (event is PointerScaleEvent) {
      _vp.zoomAtWithSnap(event.localPosition, _vp.scale * event.scale);
    }
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
    _vp.stopAnimation();
    widget.onBeforeInteract?.call();
    _panZoomBaseScale = _vp.scale;
    _lastPanZoomPan = Offset.zero;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    final panDelta = event.pan - _lastPanZoomPan;
    _lastPanZoomPan = event.pan;
    if (panDelta != Offset.zero) {
      _vp.panBy(panDelta);
    }
    if ((event.scale - 1.0).abs() > 0.001) {
      _vp.zoomAtWithSnap(event.localPosition, _panZoomBaseScale * event.scale);
    }
  }

  MouseCursor _resolveCursor() {
    if (_mouseMode == _MouseMode.pan) return SystemMouseCursors.grabbing;
    if (widget.spacePressed || _c.activeTool == CanvasTool.hand) {
      return SystemMouseCursors.grab;
    }
    if (_c.activeTool == CanvasTool.select) return SystemMouseCursors.basic;
    if (_c.activeTool == CanvasTool.text) return SystemMouseCursors.text;
    if (_c.activeTool == CanvasTool.eraser) return SystemMouseCursors.basic;
    return SystemMouseCursors.precise;
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: _resolveCursor(),
      onHover: _onPointerHover,
      onExit: _onPointerExit,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            onPointerSignal: _onPointerSignal,
            onPointerPanZoomStart: _onPointerPanZoomStart,
            onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    isComplex: true,
                    willChange: false,
                    painter: CommittedLayerPainter(
                      controller: _c,
                      viewport: _vp,
                      imageCache: widget.imageCache,
                      repository: widget.repository,
                    ),
                  ),
                ),
                RepaintBoundary(
                  child: CustomPaint(
                    willChange: true,
                    painter: ActiveLayerPainter(
                      controller: _c,
                      viewport: _vp,
                    ),
                  ),
                ),
              ],
            ),
          ),
          StrokeSelectionOverlay(
            controller: _c,
            viewport: _vp,
          ),
        ],
      ),
    );
  }
}
