import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
import '../../models/stroke.dart';
import 'canvas_painters.dart';
import 'selection_overlay.dart';

class WhiteboardCanvas extends StatefulWidget {
  const WhiteboardCanvas({
    super.key,
    required this.controller,
    required this.viewport,
    required this.spacePressed,
    this.onBeforeInteract,
  });

  final BoardController controller;
  final ViewportController viewport;
  final bool spacePressed;
  final VoidCallback? onBeforeInteract;

  @override
  State<WhiteboardCanvas> createState() => _WhiteboardCanvasState();
}

class _WhiteboardCanvasState extends State<WhiteboardCanvas> {
  static const int _provisionalWindowMs = 120;
  static const double _provisionalMoveThreshold = 14.0;
  static const double _palmRadiusThreshold = 26.0;
  static const double _multiTapMoveThreshold = 12.0;
  static const int _multiTapMaxDurationMs = 260;

  // Stylus state.
  int? _activeStylusPointer;
  bool _stylusTempEraser = false;

  // Mouse / trackpad drag state.
  int? _activeMousePointer;
  bool _isMousePanning = false;
  bool _isMouseErasing = false;
  bool _isMouseLassoing = false;
  Offset _lastMousePos = Offset.zero;

  // Touch state.
  final Map<int, Offset> _touchPositions = <int, Offset>{};
  final Map<int, Offset> _touchDownPositions = <int, Offset>{};
  int? _touchCycleStartMs;
  int _touchMaxCount = 0;
  bool _touchMoved = false;
  bool _isPinchPanning = false;
  Offset? _lastPinchFocal;
  double? _lastPinchSpan;

  // Provisional single-finger touch stroke.
  int? _provisionalTouchPointer;
  Timer? _provisionalTimer;
  int? _activeTouchStrokePointer;
  bool _isTouchErasing = false;
  bool _isTouchLassoing = false;

  // Trackpad pan-zoom gesture state.
  double _panZoomBaseScale = 1.0;
  Offset _lastPanZoomPan = Offset.zero;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  @override
  void dispose() {
    _provisionalTimer?.cancel();
    super.dispose();
  }

  StrokePoint _makePoint(PointerEvent event, {double fallbackPressure = 0.5}) {
    final world = _vp.screenToWorld(event.localPosition);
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

    // Mouse or trackpad button press.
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

  // ---- Stylus (Zero-latency Freeform-style input) ----

  void _handleStylusDown(PointerDownEvent event) {
    _c.onStylusDetected();
    // Cancel any accidental provisional finger stroke immediately.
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
    } else {
      _c.beginStroke(_makePoint(event));
    }
  }

  void _handleStylusMove(PointerMoveEvent event) {
    if (event.pointer != _activeStylusPointer) return;
    final world = _vp.screenToWorld(event.localPosition);
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.applyEraserAt(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.appendLassoPoint(world);
    } else {
      _c.appendStrokePoint(_makePoint(event));
    }
  }

  void _handleStylusUp(PointerUpEvent event) {
    if (event.pointer != _activeStylusPointer) return;
    if (_stylusTempEraser || _c.activeTool == CanvasTool.eraser) {
      _c.endEraserDrag();
    } else if (_c.activeTool == CanvasTool.lasso) {
      _c.endLasso();
    } else {
      _c.commitActiveStroke();
    }
    _activeStylusPointer = null;
    _stylusTempEraser = false;
  }

  void _handleStylusCancel(PointerCancelEvent event) {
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

  // ---- Touch (Palm rejection + provisional anti-dot pinch transition) ----

  void _handleTouchDown(PointerDownEvent event) {
    // Reject obvious palm contacts while stylus is active or stylus-only mode is on.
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

    if (_activeStylusPointer != null) {
      // Ignore stray touches while stylus is writing.
      return;
    }

    // Two or more fingers -> cancel any provisional stroke and enter pinch/pan.
    if (_touchPositions.length >= 2) {
      if (_provisionalTouchPointer != null) {
        _cancelProvisionalTouch();
      } else if (_activeTouchStrokePointer != null) {
        // Also avoid leaving unintended stray ink when a second finger joins quickly.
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

    // Single finger down.
    if (_c.stylusOnlyMode) {
      // Stylus-only mode: single finger smoothly pans canvas.
      _isPinchPanning = true;
      _lastPinchFocal = event.localPosition;
      _lastPinchSpan = null;
      return;
    }

    // Finger drawing mode.
    final world = _vp.screenToWorld(event.localPosition);
    if (_c.activeTool == CanvasTool.eraser) {
      _isTouchErasing = true;
      _activeTouchStrokePointer = event.pointer;
      _c.beginEraserDrag(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _isTouchLassoing = true;
      _activeTouchStrokePointer = event.pointer;
      _c.beginLasso(world);
    } else {
      // Provisional stroke prevents dirty ink dots when user puts 2 fingers down to pinch.
      _provisionalTouchPointer = event.pointer;
      _c.beginStroke(_makePoint(event), provisional: true);
      _provisionalTimer?.cancel();
      _provisionalTimer = Timer(
        const Duration(milliseconds: _provisionalWindowMs),
        _promoteProvisionalTouch,
      );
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
      }
      return;
    }

    if (event.pointer == _provisionalTouchPointer) {
      final start = _touchDownPositions[event.pointer];
      if (start != null &&
          (event.localPosition - start).distance >= _provisionalMoveThreshold) {
        _promoteProvisionalTouch();
        _c.appendStrokePoint(_makePoint(event));
      } else {
        _c.appendStrokePoint(_makePoint(event));
      }
      return;
    }

    if (event.pointer == _activeTouchStrokePointer) {
      final world = _vp.screenToWorld(event.localPosition);
      if (_isTouchErasing) {
        _c.applyEraserAt(world);
      } else if (_isTouchLassoing) {
        _c.appendLassoPoint(world);
      } else {
        _c.appendStrokePoint(_makePoint(event));
      }
    }
  }

  void _handleTouchUp(PointerEvent event, {required bool cancelled}) {
    if (!_touchPositions.containsKey(event.pointer)) return;
    _touchPositions.remove(event.pointer);
    _touchDownPositions.remove(event.pointer);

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
      if (!cancelled &&
          !_touchMoved &&
          duration <= _multiTapMaxDurationMs) {
        if (_touchMaxCount == 2) {
          if (_c.undo()) {
            HapticFeedback.lightImpact();
            _c.showToast('已撤销', duration: const Duration(milliseconds: 900));
          }
        } else if (_touchMaxCount == 3) {
          if (_c.redo()) {
            HapticFeedback.lightImpact();
            _c.showToast('已重做', duration: const Duration(milliseconds: 900));
          }
        }
      }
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
    final panButton = (event.buttons & kSecondaryMouseButton) != 0 ||
        (event.buttons & kMiddleMouseButton) != 0;
    if (widget.spacePressed || panButton) {
      setState(() => _isMousePanning = true);
      return;
    }

    final world = _vp.screenToWorld(event.localPosition);
    if (_c.activeTool == CanvasTool.eraser) {
      _isMouseErasing = true;
      _c.beginEraserDrag(world);
    } else if (_c.activeTool == CanvasTool.lasso) {
      _isMouseLassoing = true;
      _c.beginLasso(world);
    } else {
      _c.beginStroke(_makePoint(event));
    }
  }

  void _handleMouseMove(PointerMoveEvent event) {
    if (event.pointer != _activeMousePointer) return;
    if (_isMousePanning) {
      _vp.panBy(event.localPosition - _lastMousePos);
      _lastMousePos = event.localPosition;
      return;
    }
    _lastMousePos = event.localPosition;
    final world = _vp.screenToWorld(event.localPosition);
    if (_isMouseErasing) {
      _c.applyEraserAt(world);
    } else if (_isMouseLassoing) {
      _c.appendLassoPoint(world);
    } else {
      _c.appendStrokePoint(_makePoint(event));
    }
  }

  void _handleMouseUp(PointerEvent event, {required bool cancelled}) {
    if (event.pointer != _activeMousePointer) return;
    _activeMousePointer = null;
    if (_isMousePanning) {
      setState(() => _isMousePanning = false);
      return;
    }
    if (_isMouseErasing) {
      _c.endEraserDrag();
      _isMouseErasing = false;
      return;
    }
    if (_isMouseLassoing) {
      if (cancelled) {
        _c.lassoPoints.value = const [];
        _c.isActivelyDrawing.value = false;
      } else {
        _c.endLasso();
      }
      _isMouseLassoing = false;
      return;
    }
    if (cancelled) {
      _c.cancelActiveStroke();
    } else {
      _c.commitActiveStroke();
    }
  }

  void _onPointerHover(PointerHoverEvent event) {
    if (_c.activeTool == CanvasTool.eraser && _activeStylusPointer == null) {
      _c.eraserCursorWorld.value = _vp.screenToWorld(event.localPosition);
    }
  }

  void _onPointerExit(PointerExitEvent event) {
    if (_activeMousePointer == null && _activeStylusPointer == null) {
      _c.eraserCursorWorld.value = null;
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final dy = event.scrollDelta.dy;
      final dx = event.scrollDelta.dx;
      final keys = HardwareKeyboard.instance;
      final zoomMod = keys.isMetaPressed || keys.isControlPressed;
      if (zoomMod || event.kind == PointerDeviceKind.mouse) {
        final factor = math.exp(-dy * 0.0022);
        _vp.zoomByFactor(event.localPosition, factor);
      } else {
        _vp.panBy(Offset(-dx, -dy));
      }
    } else if (event is PointerScaleEvent) {
      _vp.zoomByFactor(event.localPosition, event.scale);
    }
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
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
      _vp.zoomAt(event.localPosition, _panZoomBaseScale * event.scale);
    }
  }

  MouseCursor _resolveCursor() {
    if (_isMousePanning) return SystemMouseCursors.grabbing;
    if (widget.spacePressed) return SystemMouseCursors.grab;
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
                // Static committed layer — repaints ONLY on commit/pan/zoom/theme change.
                RepaintBoundary(
                  child: CustomPaint(
                    isComplex: true,
                    willChange: false,
                    painter: CommittedLayerPainter(
                      controller: _c,
                      viewport: _vp,
                    ),
                  ),
                ),
                // Dynamic 120Hz layer — isolated active stroke / eraser / lasso.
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
          // Selection box & quick actions overlay when strokes are selected via lasso.
          StrokeSelectionOverlay(
            controller: _c,
            viewport: _vp,
          ),
        ],
      ),
    );
  }
}
