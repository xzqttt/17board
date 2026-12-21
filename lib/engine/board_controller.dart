import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/board.dart';
import '../models/board_item.dart';
import '../models/canvas_action.dart';
import '../models/ruler_state.dart';
import '../models/stroke.dart';
import '../storage/board_merger.dart';
import '../storage/board_repository.dart';
import 'alignment_guides.dart';
import 'hit_test.dart';
import 'ink_engine.dart';
import 'shape_recognizer.dart';
import 'spatial_index.dart';
import 'viewport_controller.dart';

class PenSettings {
  PenSettings({required this.size, required this.opacity});

  double size;
  double opacity;
}

typedef ConnectorDraft = ({
  ui.Offset start,
  ui.Offset end,
  String? startItemId,
  AnchorSide? startAnchor,
  String? targetItemId,
  AnchorSide? targetAnchor,
});

class BoardController extends ChangeNotifier {
  BoardController({
    required BoardDocument document,
    required this.viewport,
    this.repository,
    this.autosaveDelay = const Duration(milliseconds: 800),
  }) : _document = document {
    viewport.loadFromData(document.viewport);
    viewport.addListener(_onViewportChanged);
    _rebuildIndices();
  }

  static const int maxHistory = 150;
  static const Uuid _uuid = Uuid();

  static const List<int> lightPalette = [
    0xFF1C1C1E,
    0xFF0A84FF,
    0xFFFF3B30,
    0xFF0F9D8A,
    0xFFFF9500,
  ];

  static const List<int> darkPalette = [
    0xFFF5F5F7,
    0xFF409CFF,
    0xFFFF5A52,
    0xFF28C7AE,
    0xFFFFB340,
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

  final SpatialHashIndex _strokeIndex = SpatialHashIndex(cellSize: 256.0);
  final SpatialHashIndex _itemIndex = SpatialHashIndex(cellSize: 256.0);
  final Map<String, Stroke> _strokeById = <String, Stroke>{};
  final Map<String, BoardItem> _itemById = <String, BoardItem>{};

  final ValueNotifier<Stroke?> activeStroke = ValueNotifier<Stroke?>(null);
  final ValueNotifier<ui.Path?> activeStrokePath = ValueNotifier<ui.Path?>(null);
  final ValueNotifier<ui.Offset?> eraserCursorWorld =
      ValueNotifier<ui.Offset?>(null);
  final ValueNotifier<List<ui.Offset>> lassoPoints =
      ValueNotifier<List<ui.Offset>>(const []);
  final ValueNotifier<ui.Rect?> marqueeRectWorld = ValueNotifier<ui.Rect?>(null);
  final ValueNotifier<List<AlignmentGuideLine>> alignmentGuides =
      ValueNotifier<List<AlignmentGuideLine>>(const []);
  final ValueNotifier<RecognizedShapeResult?> snappedShapePreview =
      ValueNotifier<RecognizedShapeResult?>(null);
  final ValueNotifier<ConnectorDraft?> activeConnectorDraft =
      ValueNotifier<ConnectorDraft?>(null);
  final ValueNotifier<ui.Offset?> hoverCursorWorld =
      ValueNotifier<ui.Offset?>(null);
  final ValueNotifier<RulerState> rulerState =
      ValueNotifier<RulerState>(const RulerState());
  final ValueNotifier<bool> isActivelyDrawing = ValueNotifier<bool>(false);
  final ValueNotifier<String?> toastMessage = ValueNotifier<String?>(null);

  CanvasTool _activeTool = CanvasTool.pen;
  CanvasTool get activeTool => _activeTool;

  PenTool _lastPenTool = PenTool.pen;
  PenTool get lastPenTool => _lastPenTool;

  ShapeKind _activeShapeKind = ShapeKind.roundedRect;
  ShapeKind get activeShapeKind => _activeShapeKind;

  EraserMode _eraserMode = EraserMode.precision;
  EraserMode get eraserMode => _eraserMode;

  double _eraserSize = 18.0;
  double get eraserSize => _eraserSize;

  late int _colorValue =
      _document.darkCanvas ? darkPalette[0] : lightPalette[0];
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

  final Set<String> _selectedItemIds = <String>{};
  Set<String> get selectedItemIds => Set<String>.unmodifiable(_selectedItemIds);

  bool get hasSelection =>
      _selectedStrokeIds.isNotEmpty || _selectedItemIds.isNotEmpty;

  BoardItem? get singleSelectedItem {
    if (_selectedItemIds.length != 1 || _selectedStrokeIds.isNotEmpty) {
      return null;
    }
    return _itemById[_selectedItemIds.first];
  }

  String? _editingItemId;
  String? get editingItemId => _editingItemId;

  int _activeSceneIndex = -1;
  int get activeSceneIndex => _activeSceneIndex;
  List<BoardScene> get scenes => List<BoardScene>.unmodifiable(_document.scenes);

  BoardItem? get editingItem =>
      _editingItemId == null ? null : _itemById[_editingItemId];

  ui.Rect? _selectionBounds;
  ui.Rect? get selectionBounds => _selectionBounds;

  List<BoardItem> _clipboardItems = const [];
  List<Stroke> _clipboardStrokes = const [];

  final List<CanvasAction> _undoStack = <CanvasAction>[];
  final List<CanvasAction> _redoStack = <CanvasAction>[];
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  Timer? _autosaveTimer;
  Timer? _toastTimer;
  bool _dirty = false;
  bool _disposed = false;
  BoardDocument? _pendingRemoteDocument;

  IncrementalInkSession? _inkSession;

  bool _isEraserDragging = false;
  final Map<String, IndexedStroke> _eraseOriginals = <String, IndexedStroke>{};
  final Set<String> _eraseGeneratedIds = <String>{};
  bool _eraseChangedAnything = false;

  Map<String, Stroke>? _transformStrokesBefore;
  Map<String, BoardItem>? _transformItemsBefore;
  bool _transformChanged = false;

  Stroke? _provisionalStroke;
  bool get hasProvisionalStroke => _provisionalStroke != null;

  List<int> get quickPalette =>
      _document.darkCanvas ? darkPalette : lightPalette;

  PenSettings settingsFor(PenTool tool) => _penSettings[tool]!;

  PenTool get activePenTool => _toolAsPen(_activeTool) ?? _lastPenTool;

  bool get isPenToolActive => _toolAsPen(_activeTool) != null;

  bool get isDrawingToolActive =>
      _toolAsPen(_activeTool) != null ||
      _activeTool == CanvasTool.eraser ||
      _activeTool == CanvasTool.lasso;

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

  int _nextZIndex() {
    var maxZ = 0;
    for (final s in _document.strokes) {
      if (s.zIndex > maxZ) maxZ = s.zIndex;
    }
    for (final i in _document.items) {
      if (i.zIndex > maxZ) maxZ = i.zIndex;
    }
    return maxZ + 1;
  }

  int _minZIndex() {
    var minZ = 0;
    for (final s in _document.strokes) {
      if (s.zIndex < minZ) minZ = s.zIndex;
    }
    for (final i in _document.items) {
      if (i.zIndex < minZ) minZ = i.zIndex;
    }
    return minZ - 1;
  }

  void _rebuildIndices() {
    _strokeById.clear();
    _itemById.clear();
    final strokeEntries = <({String id, ui.Rect bounds})>[];
    for (final s in _document.strokes) {
      _strokeById[s.id] = s;
      strokeEntries.add((id: s.id, bounds: s.bounds));
    }
    _strokeIndex.rebuild(strokeEntries);

    final itemEntries = <({String id, ui.Rect bounds})>[];
    for (final item in _document.items) {
      _itemById[item.id] = item;
      itemEntries.add((id: item.id, bounds: item.bounds));
    }
    _itemIndex.rebuild(itemEntries);
  }

  List<Stroke> queryVisibleStrokes(ui.Rect worldRect) {
    final ids = _strokeIndex.queryRect(worldRect);
    if (ids.isEmpty) return const [];
    final out = <Stroke>[];
    for (final id in ids) {
      final s = _strokeById[id];
      if (s != null && worldRect.overlaps(s.bounds)) {
        out.add(s);
      }
    }
    return out;
  }

  List<BoardItem> queryVisibleItems(ui.Rect worldRect) {
    final ids = _itemIndex.queryRect(worldRect);
    if (ids.isEmpty) return const [];
    final out = <BoardItem>[];
    for (final id in ids) {
      final item = _itemById[id];
      if (item != null && worldRect.overlaps(item.bounds)) {
        out.add(item);
      }
    }
    return out;
  }

  BoardItem? itemById(String id) => _itemById[id];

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
      case CanvasTool.select:
      case CanvasTool.hand:
      case CanvasTool.eraser:
      case CanvasTool.lasso:
      case CanvasTool.stickyNote:
      case CanvasTool.text:
      case CanvasTool.shape:
      case CanvasTool.connector:
        return null;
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

  void showToast(
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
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
    if (tool != CanvasTool.lasso &&
        tool != CanvasTool.select &&
        tool != CanvasTool.hand &&
        hasSelection) {
      _clearSelectionInternal();
    }
    if (tool != CanvasTool.eraser) {
      eraserCursorWorld.value = null;
    }
    if (tool != CanvasTool.select) {
      marqueeRectWorld.value = null;
      alignmentGuides.value = const [];
    }
    if (tool != CanvasTool.connector) {
      activeConnectorDraft.value = null;
    }
    notifyListeners();
  }

  void setActiveShapeKind(ShapeKind kind) {
    _activeShapeKind = kind;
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

  // ---- Scenes (cross-device viewport bookmarks) ----

  BoardScene addSceneFromViewport(ui.Size viewportSize, {String? title}) {
    final rect = viewport.visibleWorldRect(viewportSize);
    final now = DateTime.now().millisecondsSinceEpoch;
    final idx = _document.scenes.length + 1;
    final scene = BoardScene(
      id: newId(),
      title: (title != null && title.trim().isNotEmpty) ? title.trim() : '场景 $idx',
      left: rect.left,
      top: rect.top,
      width: math.max(16.0, rect.width),
      height: math.max(16.0, rect.height),
      createdAtMs: now,
      updatedAtMs: now,
    );
    _document.scenes.add(scene);
    _activeSceneIndex = _document.scenes.length - 1;
    _touchDocument();
    notifyListeners();
    return scene;
  }

  void updateSceneViewport(String sceneId, ui.Size viewportSize) {
    final idx = _document.scenes.indexWhere((s) => s.id == sceneId);
    if (idx < 0) return;
    final rect = viewport.visibleWorldRect(viewportSize);
    _document.scenes[idx] = _document.scenes[idx].copyWith(
      left: rect.left,
      top: rect.top,
      width: math.max(16.0, rect.width),
      height: math.max(16.0, rect.height),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _touchDocument();
    notifyListeners();
  }

  void renameScene(String sceneId, String nextTitle) {
    final trimmed = nextTitle.trim();
    if (trimmed.isEmpty) return;
    final idx = _document.scenes.indexWhere((s) => s.id == sceneId);
    if (idx < 0) return;
    _document.scenes[idx] = _document.scenes[idx].copyWith(
      title: trimmed,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _touchDocument();
    notifyListeners();
  }

  void deleteScene(String sceneId) {
    final idx = _document.scenes.indexWhere((s) => s.id == sceneId);
    if (idx < 0) return;
    _document.scenes.removeAt(idx);
    _document.deletedIds[sceneId] = DateTime.now().millisecondsSinceEpoch;
    if (_document.scenes.isEmpty) {
      _activeSceneIndex = -1;
    } else if (_activeSceneIndex >= _document.scenes.length) {
      _activeSceneIndex = _document.scenes.length - 1;
    }
    _touchDocument();
    notifyListeners();
  }

  void reorderScene(int oldIndex, int newIndex) {
    final len = _document.scenes.length;
    if (oldIndex < 0 || oldIndex >= len || newIndex < 0 || newIndex >= len || oldIndex == newIndex) {
      return;
    }
    final moved = _document.scenes.removeAt(oldIndex);
    _document.scenes.insert(newIndex, moved);
    if (_activeSceneIndex == oldIndex) {
      _activeSceneIndex = newIndex;
    } else if (oldIndex < _activeSceneIndex && newIndex >= _activeSceneIndex) {
      _activeSceneIndex--;
    } else if (oldIndex > _activeSceneIndex && newIndex <= _activeSceneIndex) {
      _activeSceneIndex++;
    }
    _touchDocument();
    notifyListeners();
  }

  void setActiveSceneIndex(int index) {
    if (_document.scenes.isEmpty) {
      _activeSceneIndex = -1;
    } else {
      _activeSceneIndex = index.clamp(0, _document.scenes.length - 1);
    }
    notifyListeners();
  }

  ({ui.Offset pan, double scale}) computeSceneCamera(
    BoardScene scene,
    ui.Size viewportSize, {
    double padding = 32.0,
  }) {
    final rect = scene.worldRect;
    final availW = math.max(1.0, viewportSize.width - padding * 2);
    final availH = math.max(1.0, viewportSize.height - padding * 2);
    final contentW = math.max(1.0, rect.width);
    final contentH = math.max(1.0, rect.height);
    final targetScale = math
        .min(availW / contentW, availH / contentH)
        .clamp(ViewportController.minScale, 4.0);
    final screenCenter =
        ui.Offset(viewportSize.width * 0.5, viewportSize.height * 0.5);
    final targetPan = screenCenter - rect.center * targetScale;
    return (pan: targetPan, scale: targetScale);
  }

  // ---- Ruler ----

  void toggleRuler(ui.Offset viewportCenterWorld) {
    final curr = rulerState.value;
    if (curr.visible) {
      rulerState.value = curr.copyWith(visible: false);
    } else {
      rulerState.value = RulerState(
        visible: true,
        center: viewportCenterWorld,
        angleRad: 0.0,
        length: 420.0 / viewport.scale.clamp(0.4, 2.5),
      );
    }
    notifyListeners();
  }

  void updateRuler(RulerState next) {
    rulerState.value = next;
  }

  // ---- Active stroke lifecycle (120Hz O(1) incremental updates) ----

  void beginStroke(
    StrokePoint firstPoint, {
    PenTool? toolOverride,
    bool provisional = false,
  }) {
    final pen = toolOverride ?? activePenTool;
    final settings = _penSettings[pen]!;
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = IncrementalInkSession(
      id: newId(),
      tool: pen,
      colorValue: _colorValue,
      size: settings.size,
      opacity: settings.opacity,
      createdAtMs: now,
      zIndex: _nextZIndex(),
      firstPoint: firstPoint,
    );
    _inkSession = session;
    final stroke = session.toStroke();
    _provisionalStroke = provisional ? stroke : null;
    snappedShapePreview.value = null;
    activeStroke.value = stroke;
    activeStrokePath.value = session.livePath;
    isActivelyDrawing.value = true;
  }

  void appendStrokePoint(StrokePoint point) {
    final session = _inkSession;
    if (session == null) return;
    final prevLen = session.pointCount;
    session.addPoint(point);
    if (session.pointCount == prevLen) return;
    final stroke = session.toStroke();
    if (_provisionalStroke != null) {
      _provisionalStroke = stroke;
    }
    snappedShapePreview.value = null;
    activeStroke.value = stroke;
    activeStrokePath.value = session.livePath;
  }

  void promoteProvisionalStroke() {
    _provisionalStroke = null;
  }

  void cancelActiveStroke() {
    _inkSession = null;
    _provisionalStroke = null;
    activeStroke.value = null;
    activeStrokePath.value = null;
    snappedShapePreview.value = null;
    isActivelyDrawing.value = false;
    _flushPendingRemoteDocument();
  }

  void commitActiveStroke() {
    final snapped = snappedShapePreview.value;
    if (snapped != null) {
      commitRecognizedShape(snapped);
      return;
    }
    final session = _inkSession;
    final stroke = session?.toStroke() ?? activeStroke.value;
    _inkSession = null;
    _provisionalStroke = null;
    activeStroke.value = null;
    activeStrokePath.value = null;
    snappedShapePreview.value = null;
    isActivelyDrawing.value = false;
    if (stroke == null || stroke.points.isEmpty) {
      _flushPendingRemoteDocument();
      return;
    }
    _document.strokes.add(stroke);
    _strokeById[stroke.id] = stroke;
    _strokeIndex.upsert(stroke.id, stroke.bounds);
    _document.deletedIds.remove(stroke.id);
    _pushAction(AddStrokeAction(stroke));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
    _flushPendingRemoteDocument();
  }

  void commitRecognizedShape(RecognizedShapeResult result) {
    final stroke = activeStroke.value;
    _inkSession = null;
    _provisionalStroke = null;
    activeStroke.value = null;
    activeStrokePath.value = null;
    snappedShapePreview.value = null;
    isActivelyDrawing.value = false;

    final now = DateTime.now().millisecondsSinceEpoch;
    final item = result.toBoardItem(
      id: newId(),
      colorValue: stroke?.colorValue ?? _colorValue,
      strokeWidth: (stroke?.size ?? 2.8).clamp(1.8, 12.0),
      nowMs: now,
      zIndex: _nextZIndex(),
    );
    _addItemsInternal([item], selectCreated: false, recordUndo: true);
    showToast('已自动规整为图形');
  }

  // ---- Item Creation ----

  void _addItemsInternal(
    List<BoardItem> created, {
    required bool selectCreated,
    required bool recordUndo,
  }) {
    if (created.isEmpty) return;
    for (final item in created) {
      _document.items.add(item);
      _itemById[item.id] = item;
      _itemIndex.upsert(item.id, item.bounds);
      _document.deletedIds.remove(item.id);
    }
    if (selectCreated) {
      _selectedStrokeIds.clear();
      _selectedItemIds
        ..clear()
        ..addAll(created.map((e) => e.id));
      _recomputeSelectionBounds();
    }
    if (recordUndo) {
      _pushAction(AddItemsAction(created));
    }
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  StickyNoteItem addStickyNote(
    ui.Offset center, {
    int? colorValue,
    String text = '',
    bool startEditing = true,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    const w = 196.0;
    const h = 196.0;
    final note = StickyNoteItem(
      id: newId(),
      x: center.dx - w * 0.5,
      y: center.dy - h * 0.5,
      width: w,
      height: h,
      zIndex: _nextZIndex(),
      createdAtMs: now,
      updatedAtMs: now,
      text: text,
      colorValue:
          colorValue ?? stickyPalette[_document.items.length % stickyPalette.length],
    );
    _addItemsInternal([note], selectCreated: true, recordUndo: true);
    if (startEditing) {
      _editingItemId = note.id;
      notifyListeners();
    }
    return note;
  }

  TextItem addTextItem(
    ui.Offset position, {
    String text = '',
    bool centerAtPosition = false,
    bool startEditing = true,
    double? fontSize,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    const w = 220.0;
    const h = 48.0;
    final fg = _document.darkCanvas ? darkPalette[0] : lightPalette[0];
    final item = TextItem(
      id: newId(),
      x: centerAtPosition ? position.dx - w * 0.5 : position.dx,
      y: centerAtPosition ? position.dy - h * 0.5 : position.dy,
      width: w,
      height: h,
      zIndex: _nextZIndex(),
      createdAtMs: now,
      updatedAtMs: now,
      text: text,
      colorValue: fg,
      fontSize: fontSize ?? 18.0,
    );
    _addItemsInternal([item], selectCreated: true, recordUndo: true);
    if (startEditing) {
      _editingItemId = item.id;
      notifyListeners();
    }
    return item;
  }

  ShapeItem addShape(
    ShapeKind kind,
    ui.Offset center, {
    double width = 160.0,
    double height = 112.0,
    int? fillColorValue,
    int? strokeColorValue,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final accent = _document.darkCanvas ? 0xFF409CFF : 0xFF0A84FF;
    final textCol = _document.darkCanvas ? 0xFFF5F5F7 : 0xFF1C1C1E;
    final shape = ShapeItem(
      id: newId(),
      x: center.dx - width * 0.5,
      y: center.dy - height * 0.5,
      width: width,
      height: height,
      zIndex: _nextZIndex(),
      createdAtMs: now,
      updatedAtMs: now,
      shapeKind: kind,
      fillColorValue: fillColorValue ?? ((accent & 0x00FFFFFF) | 0x24000000),
      strokeColorValue: strokeColorValue ?? accent,
      strokeWidth: 2.2,
      textColorValue: textCol,
      cornerRadius: kind == ShapeKind.pill ? 999.0 : 16.0,
    );
    _addItemsInternal([shape], selectCreated: true, recordUndo: true);
    return shape;
  }

  ConnectorItem addConnector({
    required ui.Offset start,
    required ui.Offset end,
    String? startItemId,
    AnchorSide? startAnchor,
    String? endItemId,
    AnchorSide? endAnchor,
    ConnectorStyle style = ConnectorStyle.straight,
    ConnectorEndpointStyle endCap = ConnectorEndpointStyle.arrow,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final strokeCol = _document.darkCanvas ? darkPalette[0] : lightPalette[0];
    final conn = ConnectorItem(
      id: newId(),
      startX: start.dx,
      startY: start.dy,
      endX: end.dx,
      endY: end.dy,
      startItemId: startItemId,
      startAnchor: startAnchor,
      endItemId: endItemId,
      endAnchor: endAnchor,
      style: style,
      endCap: endCap,
      strokeColorValue: strokeCol,
      strokeWidth: 2.6,
      zIndex: _nextZIndex(),
      createdAtMs: now,
      updatedAtMs: now,
    );
    _addItemsInternal([conn], selectCreated: true, recordUndo: true);
    return conn;
  }

  Future<ImageItem?> addImageItem(
    Uint8List bytes, {
    required String ext,
    required ui.Offset center,
    required double naturalWidth,
    required double naturalHeight,
  }) async {
    String hash = '';
    String relativePath = '';
    if (repository != null) {
      final saved = await repository!.saveImageAsset(bytes, ext: ext);
      hash = saved.hash;
      relativePath = saved.relativePath;
    } else {
      hash = newId();
      relativePath = 'memory/$hash.$ext';
    }
    const maxDisplay = 420.0;
    final natW = math.max(1.0, naturalWidth);
    final natH = math.max(1.0, naturalHeight);
    final scale = math.min(1.0, maxDisplay / math.max(natW, natH));
    final w = math.max(64.0, natW * scale);
    final h = math.max(48.0, natH * scale);
    final now = DateTime.now().millisecondsSinceEpoch;
    final img = ImageItem(
      id: newId(),
      x: center.dx - w * 0.5,
      y: center.dy - h * 0.5,
      width: w,
      height: h,
      zIndex: _nextZIndex(),
      createdAtMs: now,
      updatedAtMs: now,
      assetHash: hash,
      relativePath: relativePath,
      originalWidth: natW,
      originalHeight: natH,
    );
    _addItemsInternal([img], selectCreated: true, recordUndo: true);
    return img;
  }

  // ---- Inline Text Editing ----

  void beginEditingItem(String id) {
    final item = _itemById[id];
    if (item == null || item.locked || item is ImageItem) return;
    _selectedStrokeIds.clear();
    _selectedItemIds
      ..clear()
      ..add(id);
    _recomputeSelectionBounds();
    _editingItemId = id;
    notifyListeners();
  }

  void commitEditingText(String id, String nextText) {
    final item = _itemById[id];
    _editingItemId = null;
    if (item == null) {
      notifyListeners();
      return;
    }
    final oldText = switch (item) {
      StickyNoteItem s => s.text,
      TextItem t => t.text,
      ShapeItem s => s.text,
      ConnectorItem c => c.label,
      ImageItem _ => '',
    };
    if (oldText == nextText) {
      if (item is TextItem && nextText.trim().isEmpty) {
        final idx = _document.items.indexWhere((e) => e.id == id);
        if (idx >= 0) {
          final removed = _document.items.removeAt(idx);
          _itemById.remove(id);
          _itemIndex.remove(id);
          _selectedItemIds.remove(id);
          _recomputeSelectionBounds();
          _boardRevision++;
          _pushAction(RemoveItemsAction([IndexedItem(index: idx, item: removed)]));
          _touchDocument();
        }
      }
      notifyListeners();
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = switch (item) {
      StickyNoteItem s =>
        s.copyWith(text: nextText, updatedAtMs: now, rev: s.rev + 1),
      TextItem t =>
        t.copyWith(text: nextText, updatedAtMs: now, rev: t.rev + 1),
      ShapeItem s =>
        s.copyWith(text: nextText, updatedAtMs: now, rev: s.rev + 1),
      ConnectorItem c =>
        c.copyWith(label: nextText, updatedAtMs: now, rev: c.rev + 1),
      ImageItem img => img,
    };
    _replaceItem(item, updated, recordUndo: true);
    _flushPendingRemoteDocument();
  }

  void stopEditing() {
    if (_editingItemId == null) return;
    _editingItemId = null;
    notifyListeners();
    _flushPendingRemoteDocument();
  }

  void _replaceItem(
    BoardItem before,
    BoardItem after, {
    required bool recordUndo,
  }) {
    final idx = _document.items.indexWhere((e) => e.id == before.id);
    if (idx < 0) return;
    _document.items[idx] = after;
    _itemById[after.id] = after;
    _itemIndex.upsert(after.id, after.bounds);
    if (recordUndo) {
      _pushAction(UpdateItemsAction(
        before: {before.id: before},
        after: {after.id: after},
      ));
    }
    _recomputeSelectionBounds();
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  // ---- Hit testing & Selection ----

  BoardItem? hitTestTopItem(ui.Offset worldPos, {double tolerance = 6.0}) {
    final candidateIds = _itemIndex.queryPoint(worldPos, tolerance + 16.0);
    if (candidateIds.isEmpty) return null;
    final hits = <BoardItem>[];
    for (final id in candidateIds) {
      final item = _itemById[id];
      if (item != null &&
          item.containsWorldPoint(worldPos, tolerance: tolerance)) {
        hits.add(item);
      }
    }
    if (hits.isEmpty) return null;
    hits.sort((a, b) => b.zIndex.compareTo(a.zIndex));
    return hits.first;
  }

  ({String itemId, AnchorSide side, ui.Offset point})? findNearestAnchor(
    ui.Offset worldPos, {
    required double radius,
    String? excludeItemId,
  }) {
    final ids = _itemIndex.queryPoint(worldPos, radius + 24.0);
    double bestDist = radius;
    ({String itemId, AnchorSide side, ui.Offset point})? best;
    for (final id in ids) {
      if (id == excludeItemId) continue;
      final item = _itemById[id];
      if (item == null || item is ConnectorItem) continue;
      for (final side in const [
        AnchorSide.top,
        AnchorSide.right,
        AnchorSide.bottom,
        AnchorSide.left,
      ]) {
        final pt = item.anchorPoint(side);
        final d = (pt - worldPos).distance;
        if (d <= bestDist) {
          bestDist = d;
          best = (itemId: item.id, side: side, point: pt);
        }
      }
    }
    return best;
  }

  bool selectItemAt(ui.Offset worldPos, {bool additive = false}) {
    final hit = hitTestTopItem(
      worldPos,
      tolerance: 8.0 / viewport.scale.clamp(0.4, 2.5),
    );
    if (hit == null) {
      if (!additive) clearSelection();
      return false;
    }
    if (!additive) {
      _selectedStrokeIds.clear();
      _selectedItemIds.clear();
    }
    final group = hit.groupId;
    if (group != null) {
      for (final item in _document.items) {
        if (item.groupId == group) {
          _selectedItemIds.add(item.id);
        }
      }
    } else if (additive && _selectedItemIds.contains(hit.id)) {
      _selectedItemIds.remove(hit.id);
    } else {
      _selectedItemIds.add(hit.id);
    }
    _recomputeSelectionBounds();
    notifyListeners();
    return true;
  }

  void selectByMarquee(ui.Rect worldRect, {bool additive = false}) {
    if (!additive) {
      _selectedStrokeIds.clear();
      _selectedItemIds.clear();
    }
    final itemIds = _itemIndex.queryRect(worldRect);
    for (final id in itemIds) {
      final item = _itemById[id];
      if (item != null && worldRect.overlaps(item.bounds)) {
        _selectedItemIds.add(id);
        final g = item.groupId;
        if (g != null) {
          for (final peer in _document.items) {
            if (peer.groupId == g) _selectedItemIds.add(peer.id);
          }
        }
      }
    }
    final strokeIds = _strokeIndex.queryRect(worldRect);
    for (final id in strokeIds) {
      final s = _strokeById[id];
      if (s != null && worldRect.overlaps(s.bounds)) {
        _selectedStrokeIds.add(id);
      }
    }
    _recomputeSelectionBounds();
    notifyListeners();
  }

  void selectAll() {
    _selectedStrokeIds
      ..clear()
      ..addAll(_document.strokes.map((s) => s.id));
    _selectedItemIds
      ..clear()
      ..addAll(_document.items.map((i) => i.id));
    _recomputeSelectionBounds();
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
    final candidateIds = _strokeIndex.queryPoint(worldPoint, radius + 32.0);
    if (candidateIds.isEmpty) return;

    if (mode == EraserMode.object) {
      final toRemove = <int>[];
      for (var i = 0; i < _document.strokes.length; i++) {
        final s = _document.strokes[i];
        if (!candidateIds.contains(s.id)) continue;
        if (hitTestStroke(s, worldPoint, radius)) {
          toRemove.add(i);
        }
      }
      if (toRemove.isEmpty) return;
      _eraseChangedAnything = true;
      for (var k = toRemove.length - 1; k >= 0; k--) {
        final idx = toRemove[k];
        final removed = _document.strokes.removeAt(idx);
        _strokeById.remove(removed.id);
        _strokeIndex.remove(removed.id);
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

    var mutated = false;
    final nextList = <Stroke>[];
    for (var i = 0; i < _document.strokes.length; i++) {
      final stroke = _document.strokes[i];
      if (!candidateIds.contains(stroke.id)) {
        nextList.add(stroke);
        continue;
      }
      final split = splitStrokeByEraser(stroke, worldPoint, radius, newId);
      if (split == null) {
        nextList.add(stroke);
        continue;
      }
      mutated = true;
      _eraseChangedAnything = true;
      _strokeById.remove(stroke.id);
      _strokeIndex.remove(stroke.id);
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
        _strokeById[piece.id] = piece;
        _strokeIndex.upsert(piece.id, piece.bounds);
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
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final orig in beforeList) {
        _document.deletedIds[orig.stroke.id] = now;
      }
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
    _selectedItemIds.clear();
    for (final item in _document.items) {
      if (isPointInPolygon(item.center, pts)) {
        _selectedItemIds.add(item.id);
      }
    }
    _recomputeSelectionBounds();
    notifyListeners();
  }

  void clearSelection() {
    if (!hasSelection && _editingItemId == null) return;
    _clearSelectionInternal();
    alignmentGuides.value = const [];
    notifyListeners();
  }

  void _clearSelectionInternal() {
    _selectedStrokeIds.clear();
    _selectedItemIds.clear();
    _selectionBounds = null;
    _editingItemId = null;
  }

  // ---- Joint Transform + Smart Alignment + Connector Tracking ----

  void beginSelectionTransform() {
    if (!hasSelection) return;
    _transformStrokesBefore = {
      for (final s in _document.strokes)
        if (_selectedStrokeIds.contains(s.id)) s.id: s,
    };
    final itemsMap = <String, BoardItem>{};
    for (final item in _document.items) {
      if (_selectedItemIds.contains(item.id) && !item.locked) {
        itemsMap[item.id] = item;
      }
    }
    for (final item in _document.items) {
      if (item is ConnectorItem &&
          !itemsMap.containsKey(item.id) &&
          ((item.startItemId != null && itemsMap.containsKey(item.startItemId)) ||
              (item.endItemId != null && itemsMap.containsKey(item.endItemId)))) {
        itemsMap[item.id] = item;
      }
    }
    _transformItemsBefore = itemsMap;
    _transformChanged = false;
    alignmentGuides.value = const [];
    isActivelyDrawing.value = true;
  }

  void updateSelectionTransform({
    ui.Offset delta = ui.Offset.zero,
    double scale = 1.0,
    ui.Offset pivot = ui.Offset.zero,
    double rotationDelta = 0.0,
    ui.Rect? resizeRect,
    bool enableSnap = false,
    ui.Rect? viewportWorldRect,
  }) {
    final sBefore = _transformStrokesBefore;
    final iBefore = _transformItemsBefore;
    if (sBefore == null && iBefore == null) return;

    var appliedDelta = delta;
    final movingIds = <String>{};
    if (iBefore != null) {
      for (final entry in iBefore.entries) {
        if (_selectedItemIds.contains(entry.key)) movingIds.add(entry.key);
      }
    }

    if (enableSnap &&
        viewportWorldRect != null &&
        resizeRect == null &&
        rotationDelta.abs() < 1e-5 &&
        (scale - 1.0).abs() < 1e-5 &&
        appliedDelta != ui.Offset.zero &&
        (movingIds.isNotEmpty || (sBefore?.isNotEmpty ?? false))) {
      ui.Rect? movingRect;
      if (iBefore != null) {
        for (final id in movingIds) {
          final r = iBefore[id]!.bounds.shift(appliedDelta);
          movingRect = movingRect == null ? r : movingRect.expandToInclude(r);
        }
      }
      if (sBefore != null) {
        for (final s in sBefore.values) {
          final r = s.bounds.shift(appliedDelta);
          movingRect = movingRect == null ? r : movingRect.expandToInclude(r);
        }
      }
      if (movingRect != null) {
        final candIds = _itemIndex.queryRect(viewportWorldRect.inflate(200.0));
        final candRects = <ui.Rect>[];
        for (final id in candIds) {
          if (movingIds.contains(id)) continue;
          final it = _itemById[id];
          if (it != null && it is! ConnectorItem) {
            candRects.add(it.bounds);
          }
        }
        final snap = AlignmentEngine.computeSnap(
          movingRect: movingRect,
          candidateRects: candRects,
          threshold: 6.0 / viewport.scale.clamp(0.3, 3.0),
        );
        appliedDelta += snap.snappedDelta;
        alignmentGuides.value = snap.guides;
      }
    } else {
      alignmentGuides.value = const [];
    }

    final now = DateTime.now().millisecondsSinceEpoch;

    if (sBefore != null && sBefore.isNotEmpty) {
      final nextStrokes = <Stroke>[];
      for (final s in _document.strokes) {
        final orig = sBefore[s.id];
        if (orig != null) {
          var transformed = orig.transformed(
            delta: appliedDelta,
            scale: scale,
            pivot: pivot,
          );
          if (rotationDelta.abs() > 1e-6) {
            transformed = transformed.rotated(
              angleRad: rotationDelta,
              pivot: pivot,
            );
          }
          final updated = transformed.copyWith(updatedAtMs: now);
          _strokeById[updated.id] = updated;
          _strokeIndex.upsert(updated.id, updated.bounds);
          nextStrokes.add(updated);
        } else {
          nextStrokes.add(s);
        }
      }
      _document.strokes = nextStrokes;
    }

    if (iBefore != null && iBefore.isNotEmpty) {
      final movedMap = <String, BoardItem>{};
      for (final entry in iBefore.entries) {
        if (!movingIds.contains(entry.key)) continue;
        final orig = entry.value;
        BoardItem next;
        if (resizeRect != null && movingIds.length == 1 && orig is! ConnectorItem) {
          next = orig.copyWithBase(
            x: resizeRect.left,
            y: resizeRect.top,
            width: math.max(24.0, resizeRect.width),
            height: math.max(24.0, resizeRect.height),
            updatedAtMs: now,
            rev: orig.rev + 1,
          );
        } else if (orig is ConnectorItem) {
          next = orig.copyWith(
            startX: pivot.dx + (orig.startX - pivot.dx) * scale + appliedDelta.dx,
            startY: pivot.dy + (orig.startY - pivot.dy) * scale + appliedDelta.dy,
            endX: pivot.dx + (orig.endX - pivot.dx) * scale + appliedDelta.dx,
            endY: pivot.dy + (orig.endY - pivot.dy) * scale + appliedDelta.dy,
            updatedAtMs: now,
            rev: orig.rev + 1,
          );
        } else {
          final c = orig.center;
          final scaledC = ui.Offset(
            pivot.dx + (c.dx - pivot.dx) * scale + appliedDelta.dx,
            pivot.dy + (c.dy - pivot.dy) * scale + appliedDelta.dy,
          );
          final finalC = rotationDelta.abs() > 1e-6
              ? rotateOffset(scaledC, pivot, rotationDelta)
              : scaledC;
          final nextW = (orig.width * scale).clamp(24.0, 6000.0);
          final nextH = (orig.height * scale).clamp(24.0, 6000.0);
          next = orig.copyWithBase(
            x: finalC.dx - nextW * 0.5,
            y: finalC.dy - nextH * 0.5,
            width: nextW,
            height: nextH,
            rotation: orig.rotation + rotationDelta,
            updatedAtMs: now,
            rev: orig.rev + 1,
          );
        }
        movedMap[orig.id] = next;
      }

      final nextItems = <BoardItem>[];
      for (final item in _document.items) {
        final direct = movedMap[item.id];
        if (direct != null) {
          _itemById[direct.id] = direct;
          _itemIndex.upsert(direct.id, direct.bounds);
          nextItems.add(direct);
          continue;
        }
        if (item is ConnectorItem && iBefore.containsKey(item.id)) {
          var sx = item.startX;
          var sy = item.startY;
          var ex = item.endX;
          var ey = item.endY;
          final sTarget =
              item.startItemId != null ? movedMap[item.startItemId] : null;
          if (sTarget != null && item.startAnchor != null) {
            final pt = sTarget.anchorPoint(item.startAnchor!);
            sx = pt.dx;
            sy = pt.dy;
          }
          final eTarget =
              item.endItemId != null ? movedMap[item.endItemId] : null;
          if (eTarget != null && item.endAnchor != null) {
            final pt = eTarget.anchorPoint(item.endAnchor!);
            ex = pt.dx;
            ey = pt.dy;
          }
          final updatedConn = item.copyWith(
            startX: sx,
            startY: sy,
            endX: ex,
            endY: ey,
            updatedAtMs: now,
            rev: item.rev + 1,
          );
          _itemById[updatedConn.id] = updatedConn;
          _itemIndex.upsert(updatedConn.id, updatedConn.bounds);
          nextItems.add(updatedConn);
        } else {
          nextItems.add(item);
        }
      }
      _document.items = nextItems;
    }

    _transformChanged = true;
    _recomputeSelectionBounds();
    _boardRevision++;
    notifyListeners();
  }

  void endSelectionTransform() {
    final sBefore = _transformStrokesBefore;
    final iBefore = _transformItemsBefore;
    _transformStrokesBefore = null;
    _transformItemsBefore = null;
    alignmentGuides.value = const [];
    isActivelyDrawing.value = false;
    if (!_transformChanged) return;

    final sAfter = <String, Stroke>{};
    if (sBefore != null) {
      for (final id in sBefore.keys) {
        final s = _strokeById[id];
        if (s != null) sAfter[id] = s;
      }
    }
    final iAfter = <String, BoardItem>{};
    if (iBefore != null) {
      for (final id in iBefore.keys) {
        final item = _itemById[id];
        if (item != null) iAfter[id] = item;
      }
    }

    if (iAfter.isEmpty && sAfter.isNotEmpty) {
      _pushAction(TransformStrokesAction(before: sBefore!, after: sAfter));
    } else {
      _pushAction(BatchTransformAction(
        strokesBefore: sBefore ?? const {},
        strokesAfter: sAfter,
        itemsBefore: iBefore ?? const {},
        itemsAfter: iAfter,
      ));
    }
    _transformChanged = false;
    _touchDocument();
    notifyListeners();
  }

  // ---- Selection Style & Organization ----

  void updateSelectedItemStyle({
    int? colorValue,
    int? strokeColorValue,
    int? textColorValue,
    double? fontSize,
    bool? bold,
    bool? italic,
    TextAlignMode? textAlign,
    ConnectorStyle? connectorStyle,
    ConnectorEndpointStyle? endCap,
    ConnectorEndpointStyle? startCap,
    double? strokeWidth,
    double? cornerRadius,
    int? borderColorValue,
    bool clearBorder = false,
    bool? shadow,
    bool resetAspectRatio = false,
  }) {
    if (_selectedItemIds.isEmpty) return;
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;

    final nextItems = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id) || item.locked) return item;
      final updated = switch (item) {
        StickyNoteItem s => s.copyWith(
            colorValue: colorValue,
            textColorValue: textColorValue,
            fontSize: fontSize,
            bold: bold,
            textAlign: textAlign,
            updatedAtMs: now,
            rev: s.rev + 1,
          ),
        TextItem t => t.copyWith(
            colorValue: textColorValue ?? colorValue,
            fontSize: fontSize,
            bold: bold,
            italic: italic,
            textAlign: textAlign,
            updatedAtMs: now,
            rev: t.rev + 1,
          ),
        ShapeItem s => s.copyWith(
            fillColorValue: colorValue,
            strokeColorValue: strokeColorValue,
            strokeWidth: strokeWidth,
            textColorValue: textColorValue,
            fontSize: fontSize,
            bold: bold,
            textAlign: textAlign,
            cornerRadius: cornerRadius,
            updatedAtMs: now,
            rev: s.rev + 1,
          ),
        ConnectorItem c => c.copyWith(
            strokeColorValue: strokeColorValue ?? colorValue,
            strokeWidth: strokeWidth,
            style: connectorStyle,
            startCap: startCap,
            endCap: endCap,
            updatedAtMs: now,
            rev: c.rev + 1,
          ),
        ImageItem img => () {
            double nextH = img.height;
            double nextY = img.y;
            if (resetAspectRatio && img.originalWidth > 0) {
              final targetH =
                  (img.width * img.originalHeight / img.originalWidth)
                      .clamp(32.0, 6000.0);
              final centerY = img.y + img.height * 0.5;
              nextH = targetH;
              nextY = centerY - targetH * 0.5;
            }
            return img.copyWith(
              y: nextY,
              height: nextH,
              cornerRadius: cornerRadius,
              borderColorValue: borderColorValue,
              clearBorder: clearBorder,
              shadow: shadow,
              updatedAtMs: now,
              rev: img.rev + 1,
            );
          }(),
      };
      if (updated != item) {
        before[item.id] = item;
        after[item.id] = updated;
        _itemById[item.id] = updated;
        _itemIndex.upsert(item.id, updated.bounds);
      }
      return updated;
    }).toList(growable: true);

    if (after.isEmpty) return;
    _document.items = nextItems;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _recomputeSelectionBounds();
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void recolorSelection(int nextColorValue) {
    if (!hasSelection) return;
    final sBefore = <String, Stroke>{};
    final sAfter = <String, Stroke>{};
    final iBefore = <String, BoardItem>{};
    final iAfter = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;

    if (_selectedStrokeIds.isNotEmpty) {
      _document.strokes = _document.strokes.map((s) {
        if (_selectedStrokeIds.contains(s.id) && s.colorValue != nextColorValue) {
          final updated =
              s.copyWith(colorValue: nextColorValue, updatedAtMs: now);
          sBefore[s.id] = s;
          sAfter[s.id] = updated;
          _strokeById[s.id] = updated;
          return updated;
        }
        return s;
      }).toList(growable: true);
    }

    if (_selectedItemIds.isNotEmpty) {
      _document.items = _document.items.map((item) {
        if (!_selectedItemIds.contains(item.id) || item.locked) return item;
        final updated = switch (item) {
          StickyNoteItem s => s.copyWith(
              colorValue: nextColorValue,
              updatedAtMs: now,
              rev: s.rev + 1,
            ),
          TextItem t => t.copyWith(
              colorValue: nextColorValue,
              updatedAtMs: now,
              rev: t.rev + 1,
            ),
          ShapeItem s => s.copyWith(
              strokeColorValue: nextColorValue,
              fillColorValue: (nextColorValue & 0x00FFFFFF) | 0x24000000,
              updatedAtMs: now,
              rev: s.rev + 1,
            ),
          ConnectorItem c => c.copyWith(
              strokeColorValue: nextColorValue,
              updatedAtMs: now,
              rev: c.rev + 1,
            ),
          ImageItem img => img,
        };
        if (updated != item) {
          iBefore[item.id] = item;
          iAfter[item.id] = updated;
          _itemById[item.id] = updated;
        }
        return updated;
      }).toList(growable: true);
    }

    if (sAfter.isEmpty && iAfter.isEmpty) return;
    _colorValue = nextColorValue;
    if (iAfter.isEmpty) {
      _pushAction(TransformStrokesAction(before: sBefore, after: sAfter));
    } else {
      _pushAction(BatchTransformAction(
        strokesBefore: sBefore,
        strokesAfter: sAfter,
        itemsBefore: iBefore,
        itemsAfter: iAfter,
      ));
    }
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void bringSelectionToFront() {
    if (_selectedItemIds.isEmpty) return;
    var z = _nextZIndex();
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id)) return item;
      final updated =
          item.copyWithBase(zIndex: z++, updatedAtMs: now, rev: item.rev + 1);
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      return updated;
    }).toList(growable: true);
    if (after.isEmpty) return;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void sendSelectionToBack() {
    if (_selectedItemIds.isEmpty) return;
    var z = _minZIndex() - _selectedItemIds.length;
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id)) return item;
      final updated =
          item.copyWithBase(zIndex: z++, updatedAtMs: now, rev: item.rev + 1);
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      return updated;
    }).toList(growable: true);
    if (after.isEmpty) return;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void toggleLockSelection() {
    if (_selectedItemIds.isEmpty) return;
    final selected = _selectedItemIds
        .map((id) => _itemById[id])
        .whereType<BoardItem>()
        .toList();
    if (selected.isEmpty) return;
    final targetLock = selected.any((e) => !e.locked);
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id) || item.locked == targetLock) {
        return item;
      }
      final updated = item.copyWithBase(
        locked: targetLock,
        updatedAtMs: now,
        rev: item.rev + 1,
      );
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      return updated;
    }).toList(growable: true);
    if (after.isEmpty) return;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _touchDocument();
    _boardRevision++;
    showToast(targetLock ? '已锁定对象' : '已解锁对象');
    notifyListeners();
  }

  void groupSelection() {
    if (_selectedItemIds.length < 2) return;
    final gid = newId();
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id)) return item;
      final updated =
          item.copyWithBase(groupId: gid, updatedAtMs: now, rev: item.rev + 1);
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      return updated;
    }).toList(growable: true);
    _pushAction(UpdateItemsAction(before: before, after: after));
    _touchDocument();
    showToast('已组合');
    notifyListeners();
  }

  void ungroupSelection() {
    if (_selectedItemIds.isEmpty) return;
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!_selectedItemIds.contains(item.id) || item.groupId == null) {
        return item;
      }
      final updated = item.copyWithBase(
        clearGroup: true,
        updatedAtMs: now,
        rev: item.rev + 1,
      );
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      return updated;
    }).toList(growable: true);
    if (after.isEmpty) return;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _touchDocument();
    showToast('已取消组合');
    notifyListeners();
  }

  void alignSelection(String mode) {
    final targetIds = _selectedItemIds
        .where((id) => _itemById[id] != null && !_itemById[id]!.locked)
        .toList();
    if (targetIds.length < 2) return;
    final rects = targetIds.map((id) => _itemById[id]!.bounds).toList();
    var union = rects.first;
    for (var i = 1; i < rects.length; i++) {
      union = union.expandToInclude(rects[i]);
    }
    final before = <String, BoardItem>{};
    final after = <String, BoardItem>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    _document.items = _document.items.map((item) {
      if (!targetIds.contains(item.id)) return item;
      final r = item.bounds;
      final dx = switch (mode) {
        'left' => union.left - r.left,
        'centerH' => union.center.dx - r.center.dx,
        'right' => union.right - r.right,
        _ => 0.0,
      };
      final dy = switch (mode) {
        'top' => union.top - r.top,
        'centerV' => union.center.dy - r.center.dy,
        'bottom' => union.bottom - r.bottom,
        _ => 0.0,
      };
      if (dx.abs() < 1e-3 && dy.abs() < 1e-3) return item;
      final updated = item.copyWithBase(
        x: item.x + dx,
        y: item.y + dy,
        updatedAtMs: now,
        rev: item.rev + 1,
      );
      before[item.id] = item;
      after[item.id] = updated;
      _itemById[item.id] = updated;
      _itemIndex.upsert(item.id, updated.bounds);
      return updated;
    }).toList(growable: true);
    if (after.isEmpty) return;
    _pushAction(UpdateItemsAction(before: before, after: after));
    _recomputeSelectionBounds();
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void nudgeSelection(ui.Offset worldDelta) {
    if (!hasSelection || worldDelta == ui.Offset.zero) return;
    beginSelectionTransform();
    updateSelectionTransform(delta: worldDelta);
    endSelectionTransform();
  }

  void copySelection() {
    if (!hasSelection) return;
    _clipboardItems = _document.items
        .where((i) => _selectedItemIds.contains(i.id))
        .toList(growable: false);
    _clipboardStrokes = _document.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList(growable: false);
    showToast('已复制');
  }

  bool pasteInternal({ui.Offset? atWorldOffset}) {
    if (_clipboardItems.isEmpty && _clipboardStrokes.isEmpty) return false;
    final delta = atWorldOffset ??
        ui.Offset(
          24.0 / viewport.scale.clamp(0.4, 2.5),
          24.0 / viewport.scale.clamp(0.4, 2.5),
        );
    final now = DateTime.now().millisecondsSinceEpoch;
    final idMap = <String, String>{};
    for (final item in _clipboardItems) {
      idMap[item.id] = newId();
    }
    final newItems = _clipboardItems.map((item) {
      final nid = idMap[item.id]!;
      return switch (item) {
        StickyNoteItem s => s.copyWith(
            id: nid,
            x: s.x + delta.dx,
            y: s.y + delta.dy,
            zIndex: _nextZIndex(),
            createdAtMs: now,
            updatedAtMs: now,
          ),
        TextItem t => t.copyWith(
            id: nid,
            x: t.x + delta.dx,
            y: t.y + delta.dy,
            zIndex: _nextZIndex(),
            createdAtMs: now,
            updatedAtMs: now,
          ),
        ShapeItem s => s.copyWith(
            id: nid,
            x: s.x + delta.dx,
            y: s.y + delta.dy,
            zIndex: _nextZIndex(),
            createdAtMs: now,
            updatedAtMs: now,
          ),
        ConnectorItem c => c.copyWith(
            id: nid,
            startX: c.startX + delta.dx,
            startY: c.startY + delta.dy,
            endX: c.endX + delta.dx,
            endY: c.endY + delta.dy,
            startItemId: c.startItemId != null ? idMap[c.startItemId] : null,
            endItemId: c.endItemId != null ? idMap[c.endItemId] : null,
            zIndex: _nextZIndex(),
            createdAtMs: now,
            updatedAtMs: now,
          ),
        ImageItem img => img.copyWith(
            id: nid,
            x: img.x + delta.dx,
            y: img.y + delta.dy,
            zIndex: _nextZIndex(),
            createdAtMs: now,
            updatedAtMs: now,
          ),
      };
    }).toList(growable: false);

    final newStrokes = _clipboardStrokes
        .map((s) => s.transformed(delta: delta).copyWith(
              id: newId(),
              zIndex: _nextZIndex(),
              createdAtMs: now,
              updatedAtMs: now,
            ))
        .toList(growable: false);

    final actions = <CanvasAction>[];
    if (newStrokes.isNotEmpty) {
      for (final s in newStrokes) {
        _document.strokes.add(s);
        _strokeById[s.id] = s;
        _strokeIndex.upsert(s.id, s.bounds);
      }
      actions.add(DuplicateStrokesAction(newStrokes));
    }
    if (newItems.isNotEmpty) {
      for (final item in newItems) {
        _document.items.add(item);
        _itemById[item.id] = item;
        _itemIndex.upsert(item.id, item.bounds);
      }
      actions.add(AddItemsAction(newItems));
    }
    _selectedStrokeIds
      ..clear()
      ..addAll(newStrokes.map((s) => s.id));
    _selectedItemIds
      ..clear()
      ..addAll(newItems.map((i) => i.id));
    _recomputeSelectionBounds();
    _pushAction(actions.length == 1 ? actions.first : CompositeAction(actions));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
    return true;
  }

  void pastePlainText(String text, ui.Offset worldCenter) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    addTextItem(
      worldCenter,
      text: trimmed,
      centerAtPosition: true,
      startEditing: false,
    );
  }

  void duplicateSelection() {
    if (!hasSelection) return;
    final prevItems = _clipboardItems;
    final prevStrokes = _clipboardStrokes;
    _clipboardItems = _document.items
        .where((i) => _selectedItemIds.contains(i.id))
        .toList(growable: false);
    _clipboardStrokes = _document.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList(growable: false);
    pasteInternal();
    _clipboardItems = prevItems;
    _clipboardStrokes = prevStrokes;
  }

  void deleteSelection() {
    if (!hasSelection) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final strokeEntries = <IndexedStroke>[];
    for (var i = 0; i < _document.strokes.length; i++) {
      final s = _document.strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        strokeEntries.add(IndexedStroke(index: i, stroke: s));
      }
    }
    final itemEntries = <IndexedItem>[];
    for (var i = 0; i < _document.items.length; i++) {
      final item = _document.items[i];
      if (_selectedItemIds.contains(item.id) && !item.locked) {
        itemEntries.add(IndexedItem(index: i, item: item));
      }
    }
    if (strokeEntries.isEmpty && itemEntries.isEmpty) return;

    final actions = <CanvasAction>[];
    if (strokeEntries.isNotEmpty) {
      final ids = strokeEntries.map((e) => e.stroke.id).toSet();
      _document.strokes.removeWhere((s) => ids.contains(s.id));
      for (final id in ids) {
        _strokeById.remove(id);
        _strokeIndex.remove(id);
        _document.deletedIds[id] = now;
      }
      actions.add(RemoveStrokesAction(strokeEntries));
    }
    if (itemEntries.isNotEmpty) {
      final ids = itemEntries.map((e) => e.item.id).toSet();
      _document.items.removeWhere((item) => ids.contains(item.id));
      for (final id in ids) {
        _itemById.remove(id);
        _itemIndex.remove(id);
        _document.deletedIds[id] = now;
      }
      actions.add(RemoveItemsAction(itemEntries));
    }
    _clearSelectionInternal();
    _pushAction(actions.length == 1 ? actions.first : CompositeAction(actions));
    _touchDocument();
    _boardRevision++;
    notifyListeners();
  }

  void clearBoard() {
    if (_document.strokes.isEmpty && _document.items.isEmpty) return;
    final prevStrokes = List<Stroke>.from(_document.strokes);
    final prevItems = List<BoardItem>.from(_document.items);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final s in prevStrokes) {
      _document.deletedIds[s.id] = now;
    }
    for (final item in prevItems) {
      _document.deletedIds[item.id] = now;
    }
    _document.strokes.clear();
    _document.items.clear();
    _strokeById.clear();
    _itemById.clear();
    _strokeIndex.clear();
    _itemIndex.clear();
    _clearSelectionInternal();
    _pushAction(ClearBoardAction(prevStrokes, prevItems));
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

  void _applyUndo(CanvasAction action) {
    final now = DateTime.now().millisecondsSinceEpoch;
    switch (action) {
      case AddStrokeAction(:final stroke):
        _document.strokes.removeWhere((s) => s.id == stroke.id);
        _document.deletedIds[stroke.id] = now;
      case RemoveStrokesAction(:final entries):
        for (final entry in entries) {
          final insertAt = entry.index.clamp(0, _document.strokes.length);
          _document.strokes.insert(insertAt, entry.stroke.copyWith(updatedAtMs: now));
          _document.deletedIds.remove(entry.stroke.id);
        }
      case ReplaceStrokesAction(:final before, :final after):
        final afterIds = after.map((s) => s.id).toSet();
        _document.strokes.removeWhere((s) => afterIds.contains(s.id));
        for (final id in afterIds) {
          _document.deletedIds[id] = now;
        }
        for (final entry in before) {
          final insertAt = entry.index.clamp(0, _document.strokes.length);
          _document.strokes.insert(insertAt, entry.stroke.copyWith(updatedAtMs: now));
          _document.deletedIds.remove(entry.stroke.id);
        }
      case TransformStrokesAction(:final before):
        _document.strokes = _document.strokes
            .map((s) => before[s.id] ?? s)
            .toList(growable: true);
      case DuplicateStrokesAction(:final added):
        final ids = added.map((s) => s.id).toSet();
        _document.strokes.removeWhere((s) => ids.contains(s.id));
      case ClearBoardAction(:final previousStrokes, :final previousItems):
        _document.strokes = List<Stroke>.from(previousStrokes);
        _document.items = List<BoardItem>.from(previousItems);
        for (final s in previousStrokes) {
          _document.deletedIds.remove(s.id);
        }
        for (final item in previousItems) {
          _document.deletedIds.remove(item.id);
        }
      case AddItemsAction(:final items):
        final ids = items.map((e) => e.id).toSet();
        _document.items.removeWhere((e) => ids.contains(e.id));
        for (final id in ids) {
          _document.deletedIds[id] = now;
        }
      case RemoveItemsAction(:final entries):
        for (final entry in entries) {
          final insertAt = entry.index.clamp(0, _document.items.length);
          _document.items.insert(insertAt, entry.item);
          _document.deletedIds.remove(entry.item.id);
        }
      case UpdateItemsAction(:final before):
        _document.items = _document.items
            .map((e) => before[e.id] ?? e)
            .toList(growable: true);
      case BatchTransformAction(:final strokesBefore, :final itemsBefore):
        if (strokesBefore.isNotEmpty) {
          _document.strokes = _document.strokes
              .map((s) => strokesBefore[s.id] ?? s)
              .toList(growable: true);
        }
        if (itemsBefore.isNotEmpty) {
          _document.items = _document.items
              .map((e) => itemsBefore[e.id] ?? e)
              .toList(growable: true);
        }
      case CompositeAction(:final actions):
        for (var i = actions.length - 1; i >= 0; i--) {
          _applyUndo(actions[i]);
        }
    }
  }

  void _applyRedo(CanvasAction action) {
    final now = DateTime.now().millisecondsSinceEpoch;
    switch (action) {
      case AddStrokeAction(:final stroke):
        _document.strokes.add(stroke.copyWith(updatedAtMs: now));
        _document.deletedIds.remove(stroke.id);
      case RemoveStrokesAction(:final entries):
        final ids = entries.map((e) => e.stroke.id).toSet();
        _document.strokes.removeWhere((s) => ids.contains(s.id));
        for (final id in ids) {
          _document.deletedIds[id] = now;
        }
      case ReplaceStrokesAction(:final before, :final after):
        final beforeIds = before.map((e) => e.stroke.id).toSet();
        _document.strokes.removeWhere((s) => beforeIds.contains(s.id));
        for (final id in beforeIds) {
          _document.deletedIds[id] = now;
        }
        _document.strokes.addAll(after);
        for (final s in after) {
          _document.deletedIds.remove(s.id);
        }
      case TransformStrokesAction(:final after):
        _document.strokes = _document.strokes
            .map((s) => after[s.id] ?? s)
            .toList(growable: true);
      case DuplicateStrokesAction(:final added):
        _document.strokes.addAll(added);
        for (final s in added) {
          _document.deletedIds.remove(s.id);
        }
      case ClearBoardAction(:final previousStrokes, :final previousItems):
        for (final s in previousStrokes) {
          _document.deletedIds[s.id] = now;
        }
        for (final item in previousItems) {
          _document.deletedIds[item.id] = now;
        }
        _document.strokes.clear();
        _document.items.clear();
      case AddItemsAction(:final items):
        _document.items.addAll(items);
        for (final item in items) {
          _document.deletedIds.remove(item.id);
        }
      case RemoveItemsAction(:final entries):
        final ids = entries.map((e) => e.item.id).toSet();
        _document.items.removeWhere((e) => ids.contains(e.id));
        for (final id in ids) {
          _document.deletedIds[id] = now;
        }
      case UpdateItemsAction(:final after):
        _document.items = _document.items
            .map((e) => after[e.id] ?? e)
            .toList(growable: true);
      case BatchTransformAction(:final strokesAfter, :final itemsAfter):
        if (strokesAfter.isNotEmpty) {
          _document.strokes = _document.strokes
              .map((s) => strokesAfter[s.id] ?? s)
              .toList(growable: true);
        }
        if (itemsAfter.isNotEmpty) {
          _document.items = _document.items
              .map((e) => itemsAfter[e.id] ?? e)
              .toList(growable: true);
        }
      case CompositeAction(:final actions):
        for (final sub in actions) {
          _applyRedo(sub);
        }
    }
  }

  bool undo() {
    if (_undoStack.isEmpty) return false;
    final action = _undoStack.removeLast();
    _redoStack.add(action);
    _clearSelectionInternal();
    _applyUndo(action);
    _rebuildIndices();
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
    _applyRedo(action);
    _rebuildIndices();
    _touchDocument();
    _boardRevision++;
    notifyListeners();
    return true;
  }

  // ---- Viewport helpers ----

  ui.Rect? computeContentBounds() {
    ui.Rect? bounds = computeAllStrokesBounds(_document.strokes);
    for (final item in _document.items) {
      final b = item.bounds;
      if (b.isEmpty) continue;
      bounds = bounds == null ? b : bounds.expandToInclude(b);
    }
    return bounds;
  }

  void fitContentToViewport(ui.Size viewportSize) {
    final bounds = computeContentBounds();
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
    if (!hasSelection) {
      _selectionBounds = null;
      return;
    }
    ui.Rect? combined;
    for (final id in _selectedStrokeIds) {
      final s = _strokeById[id];
      if (s != null) {
        combined =
            combined == null ? s.bounds : combined.expandToInclude(s.bounds);
      }
    }
    for (final id in _selectedItemIds) {
      final item = _itemById[id];
      if (item != null) {
        combined = combined == null
            ? item.bounds
            : combined.expandToInclude(item.bounds);
      }
    }
    _selectionBounds = combined;
  }

  // ---- Board switching & persistence ----

  void _flushPendingRemoteDocument() {
    final pending = _pendingRemoteDocument;
    if (pending == null || isActivelyDrawing.value || _editingItemId != null) {
      return;
    }
    _pendingRemoteDocument = null;
    applyRemoteDocument(pending);
  }

  /// Merges a pulled remote board into the live canvas without triggering a push loop.
  void applyRemoteDocument(BoardDocument remote) {
    if (_disposed || remote.id != _document.id) return;
    if (isActivelyDrawing.value || _editingItemId != null) {
      _pendingRemoteDocument = remote;
      return;
    }
    final merged = BoardMerger.merge(
      _document,
      remote,
      preserveLocalViewport: true,
    );
    final changed = BoardMerger.hasContentDifference(_document, merged);
    merged.viewport = viewport.toData();
    if (!changed && merged.rev == _document.rev) return;

    _document = merged;
    if (_document.scenes.isEmpty) {
      _activeSceneIndex = -1;
    } else if (_activeSceneIndex >= _document.scenes.length) {
      _activeSceneIndex = _document.scenes.length - 1;
    } else if (_activeSceneIndex < 0) {
      _activeSceneIndex = 0;
    }
    _rebuildIndices();
    _selectedStrokeIds.removeWhere((id) => !_strokeById.containsKey(id));
    _selectedItemIds.removeWhere((id) => !_itemById.containsKey(id));
    _recomputeSelectionBounds();
    if (changed) {
      _boardRevision++;
      notifyListeners();
    }
  }

  Future<void> switchDocument(BoardDocument nextDoc) async {
    await flushSave();
    _undoStack.clear();
    _redoStack.clear();
    _pendingRemoteDocument = null;
    _clearSelectionInternal();
    cancelActiveStroke();
    _document = nextDoc;
    _activeSceneIndex = nextDoc.scenes.isEmpty ? -1 : 0;
    _colorValue = nextDoc.darkCanvas ? darkPalette[0] : lightPalette[0];
    viewport.loadFromData(nextDoc.viewport);
    _rebuildIndices();
    _boardRevision++;
    await repository?.setLastOpenedBoardId(nextDoc.id);
    notifyListeners();
  }

  void _touchDocument() {
    _document.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _document.rev++;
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
    activeStrokePath.dispose();
    eraserCursorWorld.dispose();
    lassoPoints.dispose();
    marqueeRectWorld.dispose();
    alignmentGuides.dispose();
    snappedShapePreview.dispose();
    activeConnectorDraft.dispose();
    hoverCursorWorld.dispose();
    rulerState.dispose();
    isActivelyDrawing.dispose();
    toastMessage.dispose();
    super.dispose();
  }
}
