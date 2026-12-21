import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board.dart';
import '../../models/stroke.dart';
import '../../storage/board_exporter.dart';
import '../../storage/board_repository.dart';
import '../canvas/whiteboard_canvas.dart';
import '../theme/board_theme.dart';
import '../toolbar/floating_dock.dart';
import '../toolbar/frosted_pill.dart';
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
  });

  final BoardController controller;
  final ViewportController viewport;
  final BoardRepository? repository;

  @override
  State<WhiteboardScreen> createState() => _WhiteboardScreenState();
}

enum _PopoverKind { none, toolOptions, palette }

class _WhiteboardScreenState extends State<WhiteboardScreen>
    with WidgetsBindingObserver {
  final FocusNode _focusNode = FocusNode(debugLabel: 'whiteboard_shortcuts');
  _PopoverKind _popover = _PopoverKind.none;
  bool _spacePressed = false;
  bool _isExporting = false;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_c.flushSave());
    }
  }

  void _closePopover() {
    if (_popover != _PopoverKind.none) {
      setState(() => _popover = _PopoverKind.none);
    }
  }

  void _onToolTapped(CanvasTool tool) {
    if (_c.activeTool == tool && tool != CanvasTool.lasso) {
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

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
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
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_c.selectedStrokeIds.isNotEmpty) {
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
        _c.selectTool(CanvasTool.pen);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit2) {
        _c.selectTool(CanvasTool.marker);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit3) {
        _c.selectTool(CanvasTool.highlighter);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit4) {
        _c.selectTool(CanvasTool.pencil);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyE) {
        _c.selectTool(CanvasTool.eraser);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _c.selectTool(CanvasTool.lasso);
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
        await _runExport('PNG', () => BoardExporter.exportAndSharePng(_c.document, fallbackViewportSize: size));
      case BoardMenuAction.exportSvg:
        await _runExport('SVG', () => BoardExporter.exportAndShareSvg(_c.document, fallbackViewportSize: size));
      case BoardMenuAction.exportPdf:
        await _runExport('PDF', () => BoardExporter.exportAndSharePdf(_c.document, fallbackViewportSize: size));
      case BoardMenuAction.exportBoard:
        await _runExport('.17board', () => BoardExporter.exportAndShareBoard(_c.document));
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
    } catch (e) {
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
    } catch (e) {
      _c.showToast('导入失败：文件格式无效');
    }
  }

  Future<void> _confirmClear() async {
    if (_c.document.strokes.isEmpty) {
      _c.showToast('画布已经是空的');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空画板'),
        content: const Text('清空所有笔迹？之后仍可通过撤销恢复。'),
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

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: BoardTheme.canvasBg(_c.document.darkCanvas),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Full-bleed infinite 120Hz whiteboard canvas.
            WhiteboardCanvas(
              controller: _c,
              viewport: _vp,
              spacePressed: _spacePressed,
              onBeforeInteract: _closePopover,
            ),

            // Top floating minimal bar.
            Positioned(
              left: 14 + padding.left,
              right: 14 + padding.right,
              top: 10 + padding.top,
              child: AutoFadeChrome(
                isDrawing: _c.isActivelyDrawing,
                child: ListenableBuilder(
                  listenable: _c,
                  builder: (context, _) => TopFloatingBar(
                    controller: _c,
                    isCompact: isCompact,
                    onBack: _openGallery,
                    onRename: _renameBoard,
                    onMenuAction: _handleMenuAction,
                  ),
                ),
              ),
            ),

            // Transient subtle toast banner (stylus auto-mode, undo/redo, export feedback).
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

            // Tool / Palette popover above bottom dock.
            if (_popover != _PopoverKind.none)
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

            // Bottom floating tool dock.
            Positioned(
              bottom: 14 + padding.bottom,
              left: 12,
              right: 12,
              child: Center(
                child: AutoFadeChrome(
                  isDrawing: _c.isActivelyDrawing,
                  child: ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) => FloatingDock(
                      controller: _c,
                      isCompact: isCompact,
                      onToolTapped: _onToolTapped,
                      onPaletteButtonTapped: _onPaletteTapped,
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-right zoom pill (stepper shown on Pad/PC).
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

            // Tiny non-intrusive exporting indicator.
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
