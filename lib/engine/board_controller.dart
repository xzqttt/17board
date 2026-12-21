import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/board.dart';
import '../models/canvas_action.dart';
import '../models/stroke.dart';
import '../storage/board_repository.dart';
import 'hit_test.dart';
import 'viewport_controller.dart';

class PenSettings {
  PenSettings({required this.size, required this.opacity});

  double size;
  double opacity;
}

class BoardController extends ChangeNotifier {
  BoardController({
    required BoardDocument document,
    required this.viewport,
    this.repository,
    this.autosaveDelay = const Duration(milliseconds: 800),
  }) : _document = document {
    viewport.loadFromData(document.viewport);
    viewport.addListener(_onViewportChanged);
  }

  static const int maxHistory = 150;
  static const Uuid _uuid = Uuid();

  static const List<int> lightPalette = [
    0xFF1C1C1E, // Charcoal black
    0xFF0A84FF, // Apple blue
    0xFFFF3B30, // Vermilion red
    0xFF0F9D8A, // Teal green
    0xFFFF9500, // Amber orange
  ];

  static const List<int> darkPalette = [
    0xFFF5F5F7, // Crisp off-white
    0xFF409CFF, // Luminous blue
    0xFFFF5A52, // Coral red
    0xFF28C7AE, // Mint teal
    0xFFFFB340, // Warm amber
  ];

  static const List<int> extendedPalette = [
    0xFF1C1C1E,
    0xFF48484A,
    0xFF8E8E93,
    0xFFF5F5F7,
    0xFF0A84FF,
    0xFF5E5CE6,
    0xFFAF52DE,
    0xFFFF2D55,
    0xFFFF3B30,
    0xFFFF9500,
    0xFFFFCC00,
    0xFF34C759,
    0xFF0F9D8A,
    0xFF30B0C7,
    0xFFA2845E,
  ];

  final BoardRepository? repository;
  final ViewportController viewport;
  final Duration autosaveDelay;

  BoardDocument _document;
  BoardDocument get document => _document;

  int _boardRevision = 0;
  int get boardRevision => _boardRevision;

  // High-frequency drawing layer notifiers (never trigger main widget rebuilds).
  final ValueNotifier<Stroke?> activeStroke = ValueNotifier<Stroke?>(null);
  final ValueNotifier<ui.Offset?> eraserCursorWorld =
      ValueNotifier<ui.Offset?>(null);
  final ValueNotifier<List<ui.Offset>> lassoPoints =
      ValueNotifier<List<ui.Offset>>(const []);
  final ValueNotifier<bool> isActivelyDrawing = ValueNotifier<bool>(false);
  final ValueNotifier<String?> toastMessage = ValueNotifier<String?>(null);

  CanvasTool _activeTool = CanvasTool.pen;
  CanvasTool get activeTool => _activeTool;

  PenTool _lastPenTool = PenTool.pen;
  PenTool get lastPenTool => _lastPenTool;

  EraserMode _eraserMode = EraserMode.precision;
  EraserMode get eraserMode => _eraserMode;

  double _eraserSize = 18.0;
  double get eraserSize => _eraserSize;

  late int _colorValue = _document.darkCanvas ? darkPalette[0] : lightPalette[0];
  int get colorValue => _colorValue;

  bool _stylusOnlyMode = false;
  bool get stylusOnlyMode => _stylusOnlyMode;
  bool _autoStylusTriggered = false;

  final Map<PenTool, PenSettings> _penSettings = {
    PenTool.pen: PenSettings(size: 3.0, opacity: 1.0),
    PenTool.marker: PenSettings(size: 7.5, opacity: 0.96),
    PenTool.highlighter: PenSettings(size: 20.0, opacity: 0.34),
    PenTool.pencil: PenSettings(size: 3.4, opacity: 0.76),
  };

  final Set<String> _selectedStrokeIds = <String>{};
  Set<String> get selectedStrokeIds =>
      Set<String>.unmodifiable(_selectedStrokeIds);

  ui.Rect? _selectionBounds;
  ui.Rect? get selectionBounds => _selectionBounds;

  final List<CanvasAction> _undoStack = <CanvasAction>[];
  final List<CanvasAction> _redoStack = <CanvasAction>[];
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  Timer? _autosaveTimer;
  Timer? _toastTimer;
  bool _dirty = false;
  bool _disposed = false;

  // Coalesced eraser drag state.
  bool _isEraserDragging = false;
  final Map<String, IndexedStroke> _eraseOriginals = <String, IndexedStroke>{};
  final Set<String> _eraseGeneratedIds = <String>{};
  bool _eraseChangedAnything = false;

  // Active selection transform state.
  Map<String, Stroke>? _transformBefore;
  bool _transformChanged = false;

  // Provisional stroke (touch finger drawing before palm/pinch check).
  Stroke? _provisionalStroke;
  bool get hasProvisionalStroke => _provisionalStroke != null;

  List<int> get quickPalette =>
      _document.darkCanvas ? darkPalette : lightPalette;

  PenSettings settingsFor(PenTool tool) => _penSettings[tool]!;

  PenTool get activePenTool => _toolAsPen(_activeTool) ?? _lastPenTool;

  double get activeStrokeSize {
    final pen = _toolAsPen(_activeTool);
    if (pen != null) return _penSettings[pen]!.size;
    if (_activeTool == CanvasTool.eraser) return _eraserSize;
    return _penSettings[_lastPenTool]!.size;
  }

  double get activeStrokeOpacity {
    final pen = _toolAsPen(_activeTool);
    if (pen != null) return _penSettings[pen]!.opacity;
    return 1.0;
  }

  String newId() => _uuid.v4();

  static PenTool? _toolAsPen(CanvasTool tool) {
    switch (tool) {
      case CanvasTool.pen:
        return PenTool.pen;
      case CanvasTool.marker:
        return PenTool.marker;
      case CanvasTool.highlighter:
        return PenTool.highlighter;
      case CanvasTool.pencil:
        return PenTool.pencil;
      case CanvasTool.eraser:
      case CanvasTool.lasso:
        return null;
    }
  }

  void showToast(String message, {Duration duration = const Duration(seconds: 2)}) {
    if (_disposed) return;
    _toastTimer?.cancel();
    toastMessage.value = message;
    _toastTimer = Timer(duration, () {
      if (!_disposed && toastMessage.value == message) {
        toastMessage.value = null;
      }
    });
  }

  void onStylusDetected() {
    if (!_autoStylusTriggered && !_stylusOnlyMode) {
      _autoStylusTriggered = true;
      _stylusOnlyMode = true;
      notifyListeners();
      showToast('已开启手写笔模式 · 单指平移');
    }
  }

  void toggleStylusOnlyMode() {
    _stylusOnlyMode = !_stylusOnlyMode;
    notifyListeners();
    showToast(_stylusOnlyMode ? '手写笔防误触已开启' : '已切换为手指/笔通用书写');
  }

  void selectTool(CanvasTool tool) {
    if (_activeTool == tool) return;
    _activeTool = tool;
    final pen = _toolAsPen(tool);
    if (pen != null) {
      _lastPenTool = pen;
    }
    if (tool != CanvasTool.lasso && _selectedStrokeIds.isNotEmpty) {
      _clearSelectionInternal();
    }
    if (tool != CanvasTool.eraser) {
      eraserCursorWorld.value = null;
    }
    notifyListeners();
  }

  void setActiveSize(double size) {
    if (!size.isFinite) return;
    final pen = _toolAsPen(_activeTool);
    if (pen != null) {
      final minW = pen == PenTool.highlighter ? 8.0 : 1.0;
      final maxW = pen == PenTool.highlighter ? 48.0 : 28.0;
      _penSettings[pen]!.size = size.clamp(minW, maxW);
      notifyListeners();
    } else if (_activeTool == CanvasTool.eraser) {
      _eraserSize = size.clamp(6.0, 64.0);
      notifyListeners();
    }
  }

  void setActiveOpacity(double opacity) {
    if (!opacity.isFinite) return;
    final pen = _toolAsPen(_activeTool);
    if (pen != null) {
      final minA = pen == PenTool.highlighter ? 0.14 : 0.35;
      final maxA = pen == PenTool.highlighter ? 0.55 : 1.0;
      _penSettings[pen]!.opacity = opacity.clamp(minA, maxA);
      notifyListeners();
    }
  }

  void setEraserMode(EraserMode mode) {
    if (_eraserMode == mode) return;
    _eraserMode = mode;
    notifyListeners();
  }

  void setColor(int colorValue) {
    final colorChanged = _colorValue != colorValue;
    _colorValue = colorValue;
    final switchedFromEraser = _activeTool == CanvasTool.eraser;
    if (switchedFromEraser) {
      _activeTool = _penToCanvasTool(_lastPenTool);
      eraserCursorWorld.value = null;
    }
    if (colorChanged || switchedFromEraser) {
      notifyListeners();
    }
  }

  static CanvasTool _penToCanvasTool(PenTool tool) {
    switch (tool) {
      case PenTool.pen:
        return CanvasTool.pen;
      case PenTool.marker:
        return CanvasTool.marker;
      case PenTool.highlighter:
        return CanvasTool.highlighter;
      case PenTool.pencil:
        return CanvasTool.pencil;
    }
  }

  void setPaperStyle(PaperStyle style) {
    if (_document.paperStyle == style) return;
    _document.paperStyle = style;
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void setDarkCanvas(bool dark) {
    if (_document.darkCanvas == dark) return;
    _document.darkCanvas = dark;
    // Automatically swap pure default ink color so users never draw invisible lines.
    if (dark && _colorValue == lightPalette[0]) {
      _colorValue = darkPalette[0];
    } else if (!dark && _colorValue == darkPalette[0]) {
      _colorValue = lightPalette[0];
    }
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void renameBoard(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty || _document.title == trimmed) return;
    _document.title = trimmed;
    _touchDocument();
    notifyListeners();
  }

  // ---- Active stroke lifecycle (120Hz isolated updates) ----

  void beginStroke(
    StrokePoint firstPoint, {
    PenTool? toolOverride,
    bool provisional = false,
  }) {
    final pen = toolOverride ?? activePenTool;
    final settings = _penSettings[pen]!;
    final stroke = Stroke(
      id: newId(),
      tool: pen,
      colorValue: _colorValue,
      size: settings.size,
      opacity: settings.opacity,
      points: [firstPoint],
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (provisional) {
      _provisionalStroke = stroke;
    } else {
      _provisionalStroke = null;
    }
    activeStroke.value = stroke;
    isActivelyDrawing.value = true;
  }

  void appendStrokePoint(StrokePoint point) {
    final curr = activeStroke.value;
    if (curr == null) return;
    final last = curr.points.last;
    final dx = point.x - last.x;
    final dy = point.y - last.y;
    if ((dx * dx + dy * dy) < 0.04) return;
    final nextPts = [...curr.points, point];
    final next = Stroke(
      id: curr.id,
      tool: curr.tool,
      colorValue: curr.colorValue,
      size: curr.size,
      opacity: curr.opacity,
      points: nextPts,
      createdAtMs: curr.createdAtMs,
    );
    if (_provisionalStroke != null) {
      _provisionalStroke = next;
    }
    activeStroke.value = next;
  }

  void promoteProvisionalStroke() {
    _provisionalStroke = null;
  }

  void cancelActiveStroke() {
    _provisionalStroke = null;
    activeStroke.value = null;
    isActivelyDrawing.value = false;
  }

  void commitActiveStroke() {
    final stroke = activeStroke.value;
    _provisionalStroke = null;
    activeStroke.value = null;
    isActivelyDrawing.value = false;
    if (stroke == null || stroke.points.isEmpty) return;
    _document.strokes.add(stroke);
    _pushAction(AddStrokeAction(stroke));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  // ---- Coalesced Eraser Drag ----

  void beginEraserDrag(ui.Offset worldPoint, {EraserMode? modeOverride}) {
    _isEraserDragging = true;
    _eraseOriginals.clear();
    _eraseGeneratedIds.clear();
    _eraseChangedAnything = false;
    isActivelyDrawing.value = true;
    eraserCursorWorld.value = worldPoint;
    applyEraserAt(worldPoint, modeOverride: modeOverride);
  }

  void applyEraserAt(ui.Offset worldPoint, {EraserMode? modeOverride}) {
    eraserCursorWorld.value = worldPoint;
    if (!_isEraserDragging) return;
    final mode = modeOverride ?? _eraserMode;
    final radius = _eraserSize / viewport.scale;

    if (mode == EraserMode.object) {
      final toRemove = <int>[];
      for (var i = 0; i < _document.strokes.length; i++) {
        if (hitTestStroke(_document.strokes[i], worldPoint, radius)) {
          toRemove.add(i);
        }
      }
      if (toRemove.isEmpty) return;
      _eraseChangedAnything = true;
      for (var k = toRemove.length - 1; k >= 0; k--) {
        final idx = toRemove[k];
        final removed = _document.strokes.removeAt(idx);
        if (!_eraseGeneratedIds.contains(removed.id)) {
          _eraseOriginals.putIfAbsent(
            removed.id,
            () => IndexedStroke(index: idx, stroke: removed),
          );
        } else {
          _eraseGeneratedIds.remove(removed.id);
        }
        _selectedStrokeIds.remove(removed.id);
      }
      _recomputeSelectionBounds();
      _boardRevision++;
      notifyListeners();
      return;
    }

    // Precision vector splitting eraser.
    var mutated = false;
    final nextList = <Stroke>[];
    for (var i = 0; i < _document.strokes.length; i++) {
      final stroke = _document.strokes[i];
      final split = splitStrokeByEraser(stroke, worldPoint, radius, newId);
      if (split == null) {
        nextList.add(stroke);
        continue;
      }
      mutated = true;
      _eraseChangedAnything = true;
      if (!_eraseGeneratedIds.contains(stroke.id)) {
        _eraseOriginals.putIfAbsent(
          stroke.id,
          () => IndexedStroke(index: i, stroke: stroke),
        );
      } else {
        _eraseGeneratedIds.remove(stroke.id);
      }
      _selectedStrokeIds.remove(stroke.id);
      for (final piece in split) {
        _eraseGeneratedIds.add(piece.id);
        nextList.add(piece);
      }
    }
    if (mutated) {
      _document.strokes = nextList;
      _recomputeSelectionBounds();
      _boardRevision++;
      notifyListeners();
    }
  }

  void endEraserDrag() {
    if (!_isEraserDragging) return;
    _isEraserDragging = false;
    isActivelyDrawing.value = false;
    eraserCursorWorld.value = null;

    if (_eraseChangedAnything && _eraseOriginals.isNotEmpty) {
      final beforeList = _eraseOriginals.values.toList(growable: false);
      if (_eraseGeneratedIds.isEmpty) {
        _pushAction(RemoveStrokesAction(beforeList));
      } else {
        final afterList = _document.strokes
            .where((s) => _eraseGeneratedIds.contains(s.id))
            .toList(growable: false);
        _pushAction(ReplaceStrokesAction(before: beforeList, after: afterList));
      }
      _touchDocument();
    }
    _eraseOriginals.clear();
    _eraseGeneratedIds.clear();
    _eraseChangedAnything = false;
    notifyListeners();
  }

  // ---- Lasso & Selection ----

  void beginLasso(ui.Offset worldPoint) {
    isActivelyDrawing.value = true;
    lassoPoints.value = [worldPoint];
  }

  void appendLassoPoint(ui.Offset worldPoint) {
    final pts = lassoPoints.value;
    if (pts.isEmpty) return;
    if ((worldPoint - pts.last).distance < 2.0 / viewport.scale) return;
    lassoPoints.value = [...pts, worldPoint];
  }

  void endLasso() {
    final pts = lassoPoints.value;
    lassoPoints.value = const [];
    isActivelyDrawing.value = false;
    if (pts.length < 3) {
      clearSelection();
      return;
    }
    final hits = selectStrokesByLasso(_document.strokes, pts);
    _selectedStrokeIds
      ..clear()
      ..addAll(hits);
    _recomputeSelectionBounds();
    notifyListeners();
  }

  void clearSelection() {
    if (_selectedStrokeIds.isEmpty) return;
    _clearSelectionInternal();
    notifyListeners();
  }

  void _clearSelectionInternal() {
    _selectedStrokeIds.clear();
    _selectionBounds = null;
  }

  void beginSelectionTransform() {
    if (_selectedStrokeIds.isEmpty) return;
    _transformBefore = {
      for (final s in _document.strokes)
        if (_selectedStrokeIds.contains(s.id)) s.id: s,
    };
    _transformChanged = false;
    isActivelyDrawing.value = true;
  }

  void updateSelectionTransform({
    ui.Offset delta = ui.Offset.zero,
    double scale = 1.0,
    ui.Offset pivot = ui.Offset.zero,
  }) {
    final before = _transformBefore;
    if (before == null || before.isEmpty) return;
    final nextList = <Stroke>[];
    for (final s in _document.strokes) {
      final orig = before[s.id];
      if (orig != null) {
        nextList.add(orig.transformed(delta: delta, scale: scale, pivot: pivot));
      } else {
        nextList.add(s);
      }
    }
    _document.strokes = nextList;
    _transformChanged = true;
    _recomputeSelectionBounds();
    _boardRevision++;
    notifyListeners();
  }

  void endSelectionTransform() {
    final before = _transformBefore;
    _transformBefore = null;
    isActivelyDrawing.value = false;
    if (before == null || !_transformChanged) return;
    final after = {
      for (final s in _document.strokes)
        if (before.containsKey(s.id)) s.id: s,
    };
    _pushAction(TransformStrokesAction(before: before, after: after));
    _transformChanged = false;
    _touchDocument();
    notifyListeners();
  }

  void recolorSelection(int nextColorValue) {
    if (_selectedStrokeIds.isEmpty) return;
    final before = <String, Stroke>{};
    final after = <String, Stroke>{};
    final nextList = <Stroke>[];
    for (final s in _document.strokes) {
      if (_selectedStrokeIds.contains(s.id) && s.colorValue != nextColorValue) {
        final updated = s.copyWith(colorValue: nextColorValue);
        before[s.id] = s;
        after[s.id] = updated;
        nextList.add(updated);
      } else {
        nextList.add(s);
      }
    }
    if (after.isEmpty) return;
    _document.strokes = nextList;
    _colorValue = nextColorValue;
    _pushAction(TransformStrokesAction(before: before, after: after));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void duplicateSelection() {
    if (_selectedStrokeIds.isEmpty) return;
    final offset = ui.Offset(24.0 / viewport.scale, 24.0 / viewport.scale);
    final copies = <Stroke>[];
    for (final s in _document.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        copies.add(
          s
              .transformed(delta: offset)
              .copyWith(
                id: newId(),
                createdAtMs: DateTime.now().millisecondsSinceEpoch,
              ),
        );
      }
    }
    if (copies.isEmpty) return;
    _document.strokes.addAll(copies);
    _selectedStrokeIds
      ..clear()
      ..addAll(copies.map((s) => s.id));
    _recomputeSelectionBounds();
    _pushAction(DuplicateStrokesAction(copies));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void deleteSelection() {
    if (_selectedStrokeIds.isEmpty) return;
    final entries = <IndexedStroke>[];
    for (var i = 0; i < _document.strokes.length; i++) {
      final s = _document.strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        entries.add(IndexedStroke(index: i, stroke: s));
      }
    }
    if (entries.isEmpty) return;
    _document.strokes.removeWhere((s) => _selectedStrokeIds.contains(s.id));
    _clearSelectionInternal();
    _pushAction(RemoveStrokesAction(entries));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void clearBoard() {
    if (_document.strokes.isEmpty) return;
    final prev = List<Stroke>.from(_document.strokes);
    _document.strokes.clear();
    _clearSelectionInternal();
    _pushAction(ClearBoardAction(prev));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  // ---- Undo / Redo ----

  void _pushAction(CanvasAction action) {
    _undoStack.add(action);
    if (_undoStack.length > maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  bool undo() {
    if (_undoStack.isEmpty) return false;
    final action = _undoStack.removeLast();
    _redoStack.add(action);
    _clearSelectionInternal();

    switch (action) {
      case AddStrokeAction(:final stroke):
        _document.strokes.removeWhere((s) => s.id == stroke.id);
      case RemoveStrokesAction(:final entries):
        for (final entry in entries) {
          final insertAt = entry.index.clamp(0, _document.strokes.length);
          _document.strokes.insert(insertAt, entry.stroke);
        }
      case ReplaceStrokesAction(:final before, :final after):
        final afterIds = after.map((s) => s.id).toSet();
        _document.strokes.removeWhere((s) => afterIds.contains(s.id));
        for (final entry in before) {
          final insertAt = entry.index.clamp(0, _document.strokes.length);
          _document.strokes.insert(insertAt, entry.stroke);
        }
      case TransformStrokesAction(:final before):
        _document.strokes = _document.strokes
            .map((s) => before[s.id] ?? s)
            .toList(growable: true);
      case DuplicateStrokesAction(:final added):
        final ids = added.map((s) => s.id).toSet();
        _document.strokes.removeWhere((s) => ids.contains(s.id));
      case ClearBoardAction(:final previousStrokes):
        _document.strokes = List<Stroke>.from(previousStrokes);
    }

    _touchDocument();
    _boardRevision++;
    notifyListeners();
    return true;
  }

  bool redo() {
    if (_redoStack.isEmpty) return false;
    final action = _redoStack.removeLast();
    _undoStack.add(action);
    _clearSelectionInternal();

    switch (action) {
      case AddStrokeAction(:final stroke):
        _document.strokes.add(stroke);
      case RemoveStrokesAction(:final entries):
        final ids = entries.map((e) => e.stroke.id).toSet();
        _document.strokes.removeWhere((s) => ids.contains(s.id));
      case ReplaceStrokesAction(:final before, :final after):
        final beforeIds = before.map((e) => e.stroke.id).toSet();
        _document.strokes.removeWhere((s) => beforeIds.contains(s.id));
        _document.strokes.addAll(after);
      case TransformStrokesAction(:final after):
        _document.strokes = _document.strokes
            .map((s) => after[s.id] ?? s)
            .toList(growable: true);
      case DuplicateStrokesAction(:final added):
        _document.strokes.addAll(added);
      case ClearBoardAction():
        _document.strokes.clear();
    }

    _touchDocument();
    _boardRevision++;
    notifyListeners();
    return true;
  }

  // ---- Viewport helpers ----

  void fitContentToViewport(ui.Size viewportSize) {
    final bounds = computeAllStrokesBounds(_document.strokes);
    if (bounds == null) {
      viewport.resetTo100();
      return;
    }
    final pad = math.min(viewportSize.shortestSide * 0.14, 72.0);
    viewport.fitToRect(bounds, viewportSize, padding: pad);
  }

  void _onViewportChanged() {
    _document.viewport = viewport.toData();
    _scheduleSave();
  }

  void _recomputeSelectionBounds() {
    if (_selectedStrokeIds.isEmpty) {
      _selectionBounds = null;
      return;
    }
    ui.Rect? combined;
    for (final s in _document.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        combined = combined == null ? s.bounds : combined.expandToInclude(s.bounds);
      }
    }
    _selectionBounds = combined;
  }

  // ---- Board switching & persistence ----

  Future<void> switchDocument(BoardDocument nextDoc) async {
    await flushSave();
    _undoStack.clear();
    _redoStack.clear();
    _clearSelectionInternal();
    cancelActiveStroke();
    _document = nextDoc;
    _colorValue = nextDoc.darkCanvas ? darkPalette[0] : lightPalette[0];
    viewport.loadFromData(nextDoc.viewport);
    _boardRevision++;
    await repository?.setLastOpenedBoardId(nextDoc.id);
    notifyListeners();
  }

  void _touchDocument() {
    _document.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _dirty = true;
    _scheduleSave();
  }

  void _scheduleSave() {
    if (repository == null) return;
    _dirty = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(autosaveDelay, () {
      unawaited(flushSave());
    });
  }

  Future<void> flushSave() async {
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
    if (!_dirty || repository == null) return;
    _dirty = false;
    _document.viewport = viewport.toData();
    await repository!.saveBoard(_document);
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaveTimer?.cancel();
    _toastTimer?.cancel();
    if (_dirty && repository != null) {
      _document.viewport = viewport.toData();
      unawaited(repository!.saveBoard(_document));
    }
    viewport.removeListener(_onViewportChanged);
    activeStroke.dispose();
    eraserCursorWorld.dispose();
    lassoPoints.dispose();
    isActivelyDrawing.dispose();
    toastMessage.dispose();
    super.dispose();
  }
}
