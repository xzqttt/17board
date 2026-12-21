import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board_item.dart';
import '../theme/board_theme.dart';

/// Mounts AT MOST ONE native [TextField] at the exact screen projection of the
/// currently edited item, keeping non-editing canvas rendering 100% pure Canvas.
class InlineTextEditorOverlay extends StatefulWidget {
  const InlineTextEditorOverlay({
    super.key,
    required this.controller,
    required this.viewport,
    this.onEditingFinished,
  });

  final BoardController controller;
  final ViewportController viewport;
  final VoidCallback? onEditingFinished;

  @override
  State<InlineTextEditorOverlay> createState() =>
      _InlineTextEditorOverlayState();
}

class _InlineTextEditorOverlayState extends State<InlineTextEditorOverlay> {
  TextEditingController? _textController;
  FocusNode? _focusNode;
  String? _activeId;
  bool _committed = false;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  @override
  void initState() {
    super.initState();
    _c.addListener(_syncEditor);
    _syncEditor();
  }

  @override
  void didUpdateWidget(covariant InlineTextEditorOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncEditor);
      widget.controller.addListener(_syncEditor);
      _syncEditor();
    }
  }

  void _syncEditor() {
    final nextId = _c.editingItemId;
    if (nextId == _activeId) return;

    if (_activeId != null && !_committed && _textController != null) {
      final prevId = _activeId!;
      final prevText = _textController!.text;
      _activeId = null;
      _cleanupFields();
      _c.commitEditingText(prevId, prevText);
    }

    if (nextId == null) {
      _activeId = null;
      _cleanupFields();
      if (mounted) setState(() {});
      return;
    }

    final item = _c.itemById(nextId);
    if (item == null || item is ImageItem) {
      _activeId = null;
      _cleanupFields();
      return;
    }
    final initialText = switch (item) {
      StickyNoteItem s => s.text,
      TextItem t => t.text,
      ShapeItem s => s.text,
      ConnectorItem c => c.label,
      ImageItem _ => '',
    };

    _committed = false;
    _activeId = nextId;
    _textController = TextEditingController(text: initialText)
      ..selection = TextSelection.collapsed(offset: initialText.length);
    _focusNode = FocusNode(debugLabel: 'inline_canvas_editor')
      ..addListener(_onFocusChange);

    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusNode?.requestFocus();
      });
    }
  }

  void _onFocusChange() {
    if (_focusNode != null && !_focusNode!.hasFocus && !_committed) {
      _commit();
    }
  }

  void _commit() {
    final id = _activeId;
    final ctrl = _textController;
    if (id == null || ctrl == null || _committed) return;
    _committed = true;
    final text = ctrl.text;
    _activeId = null;
    _cleanupFields();
    _c.commitEditingText(id, text);
    widget.onEditingFinished?.call();
    if (mounted) setState(() {});
  }

  void _cleanupFields() {
    _focusNode?.removeListener(_onFocusChange);
    _focusNode?.dispose();
    _focusNode = null;
    _textController?.dispose();
    _textController = null;
  }

  @override
  void dispose() {
    _c.removeListener(_syncEditor);
    _cleanupFields();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _vp]),
      builder: (context, _) {
        final id = _activeId;
        final textCtrl = _textController;
        final focus = _focusNode;
        if (id == null || textCtrl == null || focus == null) {
          return const SizedBox.shrink();
        }
        final item = _c.itemById(id);
        if (item == null || item is ImageItem) {
          return const SizedBox.shrink();
        }

        final scale = _vp.scale;
        final dark = _c.document.darkCanvas;
        final accent = BoardTheme.accent(dark);

        double fontSize;
        Color textColor;
        bool bold = false;
        bool italic = false;
        TextAlign textAlign;
        Rect screenRect;
        double padding;
        bool centerVertically = false;
        Color? fillBg;

        switch (item) {
          case StickyNoteItem s:
            final tl = _vp.worldToScreen(s.rect.topLeft);
            screenRect = Rect.fromLTWH(tl.dx, tl.dy, s.width * scale, s.height * scale);
            fontSize = s.fontSize * scale;
            textColor = Color(s.textColorValue);
            bold = s.bold;
            textAlign = s.textAlign.toUiTextAlign();
            padding = 14.0 * scale;
            centerVertically = true;
          case TextItem t:
            final tl = _vp.worldToScreen(t.rect.topLeft);
            screenRect = Rect.fromLTWH(tl.dx, tl.dy, math.max(120.0, t.width * scale), math.max(36.0, t.height * scale));
            fontSize = t.fontSize * scale;
            textColor = Color(t.colorValue);
            bold = t.bold;
            italic = t.italic;
            textAlign = t.textAlign.toUiTextAlign();
            padding = 6.0 * scale;
          case ShapeItem s:
            final tl = _vp.worldToScreen(s.rect.topLeft);
            screenRect = Rect.fromLTWH(tl.dx, tl.dy, s.width * scale, s.height * scale);
            fontSize = s.fontSize * scale;
            textColor = Color(s.textColorValue);
            bold = s.bold;
            textAlign = s.textAlign.toUiTextAlign();
            padding = 12.0 * scale;
            centerVertically = true;
          case ConnectorItem c:
            final midScreen = _vp.worldToScreen(c.midpoint);
            screenRect = Rect.fromCenter(center: midScreen, width: 160.0, height: 40.0);
            fontSize = 13.0 * scale.clamp(0.8, 1.8);
            textColor = BoardTheme.chromeInk(dark);
            textAlign = TextAlign.center;
            padding = 6.0;
            centerVertically = true;
            fillBg = BoardTheme.canvasBg(dark);
          case ImageItem _:
            return const SizedBox.shrink();
        }

        final editorBox = Transform.rotate(
          angle: item.rotation,
          child: Container(
            width: math.max(48.0, screenRect.width),
            height: math.max(36.0, screenRect.height),
            padding: EdgeInsets.all(padding.clamp(4.0, 28.0)),
            decoration: BoxDecoration(
              color: fillBg,
              borderRadius: BorderRadius.circular(8.0),
              border: Border.all(color: accent, width: 1.5),
            ),
            alignment: centerVertically ? Alignment.center : Alignment.topLeft,
            child: Focus(
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  _commit();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                controller: textCtrl,
                focusNode: focus,
                autofocus: true,
                maxLines: item is ConnectorItem ? 1 : null,
                textAlign: textAlign,
                style: TextStyle(
                  fontSize: fontSize.clamp(11.0, 96.0),
                  color: textColor,
                  height: 1.32,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: item is StickyNoteItem ? '输入便签内容…' : '输入文字…',
                  hintStyle: TextStyle(
                    fontSize: fontSize.clamp(11.0, 64.0),
                    color: textColor.withValues(alpha: 0.35),
                  ),
                ),
                onSubmitted: item is ConnectorItem ? (_) => _commit() : null,
              ),
            ),
          ),
        );

        return Positioned(
          left: screenRect.left,
          top: screenRect.top,
          child: editorBox,
        );
      },
    );
  }
}
