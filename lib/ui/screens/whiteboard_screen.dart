import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board.dart';
import '../../models/board_item.dart';
import '../../models/device_role.dart';
import '../../models/stroke.dart';
import '../../storage/board_exporter.dart';
import '../../storage/board_repository.dart';
import '../../storage/image_cache_manager.dart';
import '../../storage/sync_coordinator.dart';
import '../canvas/inline_text_editor.dart';
import '../canvas/whiteboard_canvas.dart';
import '../theme/board_theme.dart';
import '../toolbar/canvas_context_menu.dart';
import '../toolbar/floating_dock.dart';
import '../toolbar/frosted_pill.dart';
import '../toolbar/insert_bar.dart';
import '../toolbar/scenes_panel.dart';
import '../toolbar/tool_popover.dart';
import '../toolbar/top_bar.dart';
import '../toolbar/zoom_pill.dart';
import 'boards_gallery_screen.dart';

class WhiteboardScreen extends StatefulWidget {
  const WhiteboardScreen({
    super.key,
    required this.controller,
    required this.viewport,
    this.repository,
    this.deviceRoleOverride,
    this.imageCache,
    this.syncCoordinator,
  });

  final BoardController controller;
  final ViewportController viewport;
  final BoardRepository? repository;
  final DeviceRole? deviceRoleOverride;
  final ImageCacheManager? imageCache;
  final SyncCoordinator? syncCoordinator;

  @override
  State<WhiteboardScreen> createState() => _WhiteboardScreenState();
}

enum _PopoverKind { none, toolOptions, palette, shapePicker, scenes }

class _WhiteboardScreenState extends State<WhiteboardScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final FocusNode _focusNode = FocusNode(debugLabel: 'whiteboard_shortcuts');
  _PopoverKind _popover = _PopoverKind.none;
  bool _spacePressed = false;
  bool _isExporting = false;
  bool _initializedRole = false;
  late DeviceRole _role;
  bool _inkTrayOpen = true;
  late ImageCacheManager _imageCache;
  bool _ownsImageCache = false;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.imageCache != null) {
      _imageCache = widget.imageCache!;
    } else {
      _imageCache = ImageCacheManager();
      _ownsImageCache = true;
    }
    widget.syncCoordinator?.imageCache = _imageCache;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedRole) {
      _initializedRole = true;
      _role = widget.deviceRoleOverride ?? detectDeviceRole(context);
      switch (_role) {
        case DeviceRole.phone:
          _inkTrayOpen = false;
          _c.selectTool(CanvasTool.hand);
        case DeviceRole.desktop:
          _inkTrayOpen = false;
          _c.selectTool(CanvasTool.select);
        case DeviceRole.tablet:
          _inkTrayOpen = true;
          _c.selectTool(CanvasTool.pen);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    if (_ownsImageCache) {
      _imageCache.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_c.flushSave());
    } else if (state == AppLifecycleState.resumed) {
      widget.syncCoordinator?.onAppResumed();
    }
  }

  void _closePopover() {
    if (_popover != _PopoverKind.none) {
      setState(() => _popover = _PopoverKind.none);
    }
  }

  Offset _viewportCenterWorld() {
    final size = MediaQuery.sizeOf(context);
    return _vp.screenToWorld(Offset(size.width * 0.5, size.height * 0.5));
  }

  void _onToolTapped(CanvasTool tool) {
    if (_c.activeTool == tool &&
        tool != CanvasTool.lasso &&
        tool != CanvasTool.select &&
        tool != CanvasTool.hand) {
      setState(() {
        _popover = _popover == _PopoverKind.toolOptions
            ? _PopoverKind.none
            : _PopoverKind.toolOptions;
      });
    } else {
      _c.selectTool(tool);
      _closePopover();
    }
  }

  void _onPaletteTapped() {
    setState(() {
      _popover = _popover == _PopoverKind.palette
          ? _PopoverKind.none
          : _PopoverKind.palette;
    });
  }

  void _onToggleShapePicker() {
    setState(() {
      _popover = _popover == _PopoverKind.shapePicker
          ? _PopoverKind.none
          : _PopoverKind.shapePicker;
    });
  }

  void _onToggleScenesPanel() {
    setState(() {
      _popover = _popover == _PopoverKind.scenes
          ? _PopoverKind.none
          : _PopoverKind.scenes;
    });
  }

  void _jumpToScene(int index) {
    final list = _c.scenes;
    if (list.isEmpty) return;
    final wrapped = ((index % list.length) + list.length) % list.length;
    final scene = list[wrapped];
    _c.setActiveSceneIndex(wrapped);
    final cam = _c.computeSceneCamera(scene, MediaQuery.sizeOf(context));
    _vp.animateTo(cam.pan, cam.scale, this);
  }

  Future<void> _renameSceneDialog(BoardScene scene) async {
    final textController = TextEditingController(text: scene.title);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名场景'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入场景名称'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(textController.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    textController.dispose();
    if (result != null && result.trim().isNotEmpty) {
      _c.renameScene(scene.id, result);
    }
  }

  Future<void> _insertImage() async {
    _closePopover();
    try {
      const group = XTypeGroup(
        label: 'Images',
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final decoded = await ImageCacheManager.decodeBoundedImage(bytes);
      final natW = decoded.width.toDouble();
      final natH = decoded.height.toDouble();
      decoded.dispose();
      final dot = file.name.lastIndexOf('.');
      final ext = dot >= 0 ? file.name.substring(dot + 1) : 'png';
      final item = await _c.addImageItem(
        bytes,
        ext: ext,
        center: _viewportCenterWorld(),
        naturalWidth: natW,
        naturalHeight: natH,
      );
      if (item != null) {
        _imageCache.registerBytesForTest(item.relativePath, bytes);
        _c.selectTool(CanvasTool.select);
        _c.showToast('已插入图片');
      }
    } catch (_) {
      _c.showToast('插入图片失败');
    }
  }

  Future<void> _pasteFromClipboard({Offset? worldPos}) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.trim().isNotEmpty) {
      _c.pastePlainText(text, worldPos ?? _viewportCenterWorld());
      _c.showToast('已粘贴文本');
    }
  }

  Future<void> _showPhoneQuickInsertSheet() async {
    final dark = _c.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final bg = dark ? const Color(0xFF1F2127) : Colors.white;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.sticky_note_2_outlined, color: ink),
                title: Text('新建便签', style: TextStyle(color: ink)),
                onTap: () {
                  Navigator.pop(context);
                  _c.addStickyNote(_viewportCenterWorld());
                },
              ),
              ListTile(
                leading: Icon(Icons.text_fields_rounded, color: ink),
                title: Text('新建文本框', style: TextStyle(color: ink)),
                onTap: () {
                  Navigator.pop(context);
                  _c.addTextItem(_viewportCenterWorld(), centerAtPosition: true);
                },
              ),
              ListTile(
                leading: Icon(Icons.rounded_corner_rounded, color: ink),
                title: Text('插入圆角矩形', style: TextStyle(color: ink)),
                onTap: () {
                  Navigator.pop(context);
                  _c.addShape(ShapeKind.roundedRect, _viewportCenterWorld());
                },
              ),
              ListTile(
                leading: Icon(Icons.image_outlined, color: ink),
                title: Text('插入图片', style: TextStyle(color: ink)),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_insertImage());
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    // Let the inline TextField handle typing keys natively while editing.
    if (_c.editingItemId != null) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _c.stopEditing();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final primaryMod = keys.isMetaPressed || keys.isControlPressed;
    final shift = keys.isShiftPressed;

    if (key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent && !_spacePressed) {
        setState(() => _spacePressed = true);
      } else if (event is KeyUpEvent && _spacePressed) {
        setState(() => _spacePressed = false);
      }
      return KeyEventResult.handled;
    }

    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (primaryMod && key == LogicalKeyboardKey.keyZ) {
      if (shift) {
        _c.redo();
      } else {
        _c.undo();
      }
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyY) {
      _c.redo();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyA) {
      _c.selectAll();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyC) {
      _c.copySelection();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyD) {
      _c.duplicateSelection();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyV) {
      if (!_c.pasteInternal()) {
        unawaited(_pasteFromClipboard());
      }
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.keyG) {
      if (shift) {
        _c.ungroupSelection();
      } else {
        _c.groupSelection();
      }
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.bracketRight) {
      _c.bringSelectionToFront();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.bracketLeft) {
      _c.sendSelectionToBack();
      return KeyEventResult.handled;
    }
    if (primaryMod && key == LogicalKeyboardKey.digit0) {
      _c.fitContentToViewport(MediaQuery.sizeOf(context));
      return KeyEventResult.handled;
    }
    if (primaryMod &&
        (key == LogicalKeyboardKey.equal ||
            key == LogicalKeyboardKey.add ||
            key == LogicalKeyboardKey.numpadAdd)) {
      final size = MediaQuery.sizeOf(context);
      _vp.zoomByFactor(Offset(size.width * 0.5, size.height * 0.5), 1.2);
      return KeyEventResult.handled;
    }
    if (primaryMod &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract)) {
      final size = MediaQuery.sizeOf(context);
      _vp.zoomByFactor(Offset(size.width * 0.5, size.height * 0.5), 1 / 1.2);
      return KeyEventResult.handled;
    }

    // Arrow key nudging.
    if (_c.hasSelection) {
      final step = (shift ? 10.0 : 2.0) / _vp.scale.clamp(0.4, 2.5);
      if (key == LogicalKeyboardKey.arrowLeft) {
        _c.nudgeSelection(Offset(-step, 0));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _c.nudgeSelection(Offset(step, 0));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _c.nudgeSelection(Offset(0, -step));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _c.nudgeSelection(Offset(0, step));
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.pageUp) {
      if (_c.scenes.isNotEmpty) {
        _jumpToScene(_c.activeSceneIndex - 1);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.pageDown) {
      if (_c.scenes.isNotEmpty) {
        _jumpToScene(_c.activeSceneIndex + 1);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_c.hasSelection) {
        _c.deleteSelection();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      _c.clearSelection();
      _closePopover();
      return KeyEventResult.handled;
    }

    if (!primaryMod && !keys.isAltPressed) {
      if (key == LogicalKeyboardKey.digit1) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.pen);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit2) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.marker);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit3) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.highlighter);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit4) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.pencil);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyE) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.eraser);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyL) {
        setState(() => _inkTrayOpen = true);
        _c.selectTool(CanvasTool.lasso);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        _c.selectTool(CanvasTool.select);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyH) {
        _c.selectTool(CanvasTool.hand);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyN) {
        _c.addStickyNote(_viewportCenterWorld());
        _c.selectTool(CanvasTool.select);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyT) {
        _c.addTextItem(_viewportCenterWorld(), centerAtPosition: true);
        _c.selectTool(CanvasTool.select);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyS) {
        _onToggleShapePicker();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC) {
        _c.selectTool(CanvasTool.connector);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyR) {
        _c.toggleRuler(_viewportCenterWorld());
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyP) {
        setState(() {
          _inkTrayOpen = !_inkTrayOpen;
          if (_inkTrayOpen) {
            _c.selectTool(CanvasTool.pen);
          } else {
            _c.selectTool(_role == DeviceRole.phone ? CanvasTool.hand : CanvasTool.select);
          }
        });
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openGallery() async {
    final repo = widget.repository;
    if (repo == null) return;
    _closePopover();
    await _c.flushSave();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => BoardsGalleryScreen(
          repository: repo,
          currentBoardId: _c.document.id,
          syncCoordinator: widget.syncCoordinator,
          onOpenBoard: (BoardDocument doc) async {
            await _c.switchDocument(doc);
          },
        ),
      ),
    );
  }

  Future<void> _renameBoard() async {
    final textController = TextEditingController(text: _c.document.title);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名白板'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入白板名称'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(textController.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    textController.dispose();
    if (result != null && result.trim().isNotEmpty) {
      _c.renameBoard(result);
    }
  }

  Future<void> _handleMenuAction(BoardMenuAction action) async {
    _closePopover();
    final size = MediaQuery.sizeOf(context);
    switch (action) {
      case BoardMenuAction.paperDotGrid:
        _c.setPaperStyle(PaperStyle.dotGrid);
      case BoardMenuAction.paperGrid:
        _c.setPaperStyle(PaperStyle.grid);
      case BoardMenuAction.paperRuled:
        _c.setPaperStyle(PaperStyle.ruled);
      case BoardMenuAction.paperBlank:
        _c.setPaperStyle(PaperStyle.blank);
      case BoardMenuAction.toggleDarkCanvas:
        _c.setDarkCanvas(!_c.document.darkCanvas);
      case BoardMenuAction.fitContent:
        _c.fitContentToViewport(size);
      case BoardMenuAction.exportPng:
        await _runExport(
          'PNG',
          () => BoardExporter.exportAndSharePng(
            _c.document,
            fallbackViewportSize: size,
            imageCache: _imageCache,
            repository: widget.repository,
          ),
        );
      case BoardMenuAction.exportSvg:
        await _runExport(
          'SVG',
          () => BoardExporter.exportAndShareSvg(
            _c.document,
            fallbackViewportSize: size,
          ),
        );
      case BoardMenuAction.exportPdf:
        await _runExport(
          'PDF',
          () => BoardExporter.exportAndSharePdf(
            _c.document,
            fallbackViewportSize: size,
          ),
        );
      case BoardMenuAction.exportBoard:
        await _runExport(
          '.17board',
          () => BoardExporter.exportAndShareBoard(_c.document),
        );
      case BoardMenuAction.importBoard:
        await _importBoardFile();
      case BoardMenuAction.clearBoard:
        await _confirmClear();
    }
  }

  Future<void> _runExport(
    String label,
    Future<String?> Function() runner,
  ) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final path = await runner();
      if (path != null) {
        _c.showToast('已导出 $label');
      }
    } catch (_) {
      _c.showToast('导出 $label 失败');
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _importBoardFile() async {
    final repo = widget.repository;
    if (repo == null) return;
    try {
      final raw = await BoardExporter.pickBoardFileContent();
      if (raw == null) return;
      final parsed = BoardExporter.importBoardDocumentFromJson(raw);
      final imported = await repo.importBoard(parsed);
      await _c.switchDocument(imported);
      _c.showToast('已导入“${imported.title}”');
    } catch (_) {
      _c.showToast('导入失败：文件格式无效');
    }
  }

  Future<void> _confirmClear() async {
    if (_c.document.strokes.isEmpty && _c.document.items.isEmpty) {
      _c.showToast('画布已经是空的');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空画板'),
        content: const Text('清空所有笔迹与对象？之后仍可通过撤销恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: BoardTheme.dangerRed),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      _c.clearBoard();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isCompact = size.width < 600;
    final padding = MediaQuery.paddingOf(context);
    final showTopInsert = _role != DeviceRole.phone && size.width >= 680;
    final showDesktopInkDock =
        _role != DeviceRole.desktop || _inkTrayOpen || _c.isDrawingToolActive;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: BoardTheme.canvasBg(_c.document.darkCanvas),
        body: Stack(
          fit: StackFit.expand,
          children: [
            WhiteboardCanvas(
              controller: _c,
              viewport: _vp,
              spacePressed: _spacePressed,
              deviceRole: _role,
              imageCache: _imageCache,
              repository: widget.repository,
              onBeforeInteract: _closePopover,
              onContextMenu: (globalPos, worldPos) {
                unawaited(showCanvasContextMenu(
                  context: context,
                  controller: _c,
                  globalPosition: globalPos,
                  worldPosition: worldPos,
                  onPasteFromClipboard: () =>
                      unawaited(_pasteFromClipboard(worldPos: worldPos)),
                  onInsertImage: () => unawaited(_insertImage()),
                ));
              },
            ),

            // Single overlaid native TextField while editing any text/sticky/shape/connector label.
            InlineTextEditorOverlay(
              controller: _c,
              viewport: _vp,
              onEditingFinished: () => _focusNode.requestFocus(),
            ),

            // Top floating bar (with Freeform insert capsule on Desktop & Tablet).
            Positioned(
              left: 14 + padding.left,
              right: 14 + padding.right,
              top: 10 + padding.top,
              child: AutoFadeChrome(
                isDrawing: _c.isActivelyDrawing,
                child: ListenableBuilder(
                  listenable: Listenable.merge([_c, _c.rulerState]),
                  builder: (context, _) => TopFloatingBar(
                    controller: _c,
                    isCompact: isCompact,
                    onBack: _openGallery,
                    onRename: _renameBoard,
                    onMenuAction: _handleMenuAction,
                    syncCoordinator: widget.syncCoordinator,
                    centerWidget: showTopInsert
                        ? FreeformInsertBar(
                            controller: _c,
                            showInkToggle: _role == DeviceRole.desktop,
                            inkTrayOpen: _inkTrayOpen,
                            onToggleInkTray: () {
                              setState(() {
                                _inkTrayOpen = !_inkTrayOpen;
                                if (_inkTrayOpen) {
                                  _c.selectTool(CanvasTool.pen);
                                } else {
                                  _c.selectTool(CanvasTool.select);
                                }
                              });
                            },
                            onOpenShapePicker: _onToggleShapePicker,
                            onInsertImage: () => unawaited(_insertImage()),
                            onToggleRuler: () =>
                                _c.toggleRuler(_viewportCenterWorld()),
                            viewportCenterWorld: _viewportCenterWorld,
                          )
                        : null,
                  ),
                ),
              ),
            ),

            // Transient toast banner.
            Positioned(
              top: 66 + padding.top,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: ValueListenableBuilder<String?>(
                    valueListenable: _c.toastMessage,
                    builder: (context, message, _) {
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: message == null
                            ? const SizedBox.shrink()
                            : FrostedPill(
                                key: ValueKey(message),
                                dark: _c.document.darkCanvas,
                                borderRadius: 20,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                child: Text(
                                  message,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: BoardTheme.chromeInk(
                                      _c.document.darkCanvas,
                                    ),
                                  ),
                                ),
                              ),
                      );
                    },
                  ),
                ),
              ),
            ),

            // Shape picker popover anchored near top-center insert bar.
            if (_popover == _PopoverKind.shapePicker)
              Positioned(
                top: 62 + padding.top,
                left: 0,
                right: 0,
                child: Center(
                  child: ShapePickerPopover(
                    dark: _c.document.darkCanvas,
                    onPick: (kind) {
                      _c.setActiveShapeKind(kind);
                      _c.addShape(kind, _viewportCenterWorld());
                      _c.selectTool(CanvasTool.select);
                      _closePopover();
                    },
                  ),
                ),
              ),

            // Scenes drawer popover.
            if (_popover == _PopoverKind.scenes)
              Positioned(
                left: isCompact ? null : 16 + padding.left,
                right: isCompact ? 16 : null,
                bottom: (isCompact ? 78 : 66) + padding.bottom,
                child: ListenableBuilder(
                  listenable: _c,
                  builder: (context, _) => ScenesDrawerPopover(
                    controller: _c,
                    onCaptureScene: () {
                      final scene = _c.addSceneFromViewport(size);
                      _c.showToast('已保存「${scene.title}」');
                    },
                    onJumpToScene: (idx) => _jumpToScene(idx),
                    onRenameScene: (scene) => unawaited(_renameSceneDialog(scene)),
                    onUpdateScene: (scene) {
                      _c.updateSceneViewport(scene.id, size);
                      _c.showToast('已更新「${scene.title}」画面');
                    },
                    onClose: _closePopover,
                  ),
                ),
              ),

            // Tool / Palette popover above bottom dock.
            if (_popover == _PopoverKind.toolOptions ||
                _popover == _PopoverKind.palette)
              Positioned(
                bottom: (isCompact ? 78 : 84) + padding.bottom,
                left: 0,
                right: 0,
                child: Center(
                  child: ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) => ToolPopover(
                      controller: _c,
                      showPaletteOnly: _popover == _PopoverKind.palette,
                      onClose: _closePopover,
                    ),
                  ),
                ),
              ),

            // Bottom floating dock adaptive per DeviceRole.
            Positioned(
              bottom: 14 + padding.bottom,
              left: 12,
              right: 12,
              child: Center(
                child: AutoFadeChrome(
                  isDrawing: _c.isActivelyDrawing,
                  child: ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) {
                      if (_role == DeviceRole.phone && !_inkTrayOpen) {
                        return PhoneBrowseBar(
                          dark: _c.document.darkCanvas,
                          sceneCount: _c.scenes.length,
                          onEnterMarkup: () {
                            setState(() => _inkTrayOpen = true);
                            _c.selectTool(CanvasTool.pen);
                          },
                          onQuickInsert: () =>
                              unawaited(_showPhoneQuickInsertSheet()),
                          onOpenScenes: _onToggleScenesPanel,
                          onFitContent: () => _c.fitContentToViewport(size),
                        );
                      }
                      if (!showDesktopInkDock) {
                        return const SizedBox.shrink();
                      }
                      return FloatingDock(
                        controller: _c,
                        isCompact: isCompact,
                        onToolTapped: _onToolTapped,
                        onPaletteButtonTapped: _onPaletteTapped,
                        onDoneMarkup: _role == DeviceRole.phone
                            ? () {
                                _closePopover();
                                setState(() => _inkTrayOpen = false);
                                _c.selectTool(CanvasTool.hand);
                              }
                            : null,
                      );
                    },
                  ),
                ),
              ),
            ),

            // Bottom-left scenes pill (Pad / PC).
            if (!isCompact)
              Positioned(
                left: 16 + padding.left,
                bottom: 20 + padding.bottom,
                child: AutoFadeChrome(
                  isDrawing: _c.isActivelyDrawing,
                  child: ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) => ScenesNavPill(
                      controller: _c,
                      onOpenPanel: _onToggleScenesPanel,
                      onPrevScene: () => _jumpToScene(_c.activeSceneIndex - 1),
                      onNextScene: () => _jumpToScene(_c.activeSceneIndex + 1),
                    ),
                  ),
                ),
              ),

            // Bottom-right zoom pill (Pad / PC).
            if (!isCompact)
              Positioned(
                right: 16 + padding.right,
                bottom: 20 + padding.bottom,
                child: AutoFadeChrome(
                  isDrawing: _c.isActivelyDrawing,
                  child: ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) => ZoomPill(
                      viewport: _vp,
                      dark: _c.document.darkCanvas,
                      showStepper: size.width >= 760,
                      onFitOrReset: () {
                        if ((_vp.scale - 1.0).abs() > 0.05) {
                          _c.fitContentToViewport(size);
                        } else {
                          _vp.resetTo100();
                        }
                      },
                      onZoomOut: () => _vp.zoomByFactor(
                        Offset(size.width * 0.5, size.height * 0.5),
                        1 / 1.2,
                      ),
                      onZoomIn: () => _vp.zoomByFactor(
                        Offset(size.width * 0.5, size.height * 0.5),
                        1.2,
                      ),
                    ),
                  ),
                ),
              ),

            if (_isExporting)
              const Positioned(
                top: 72,
                right: 20,
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
