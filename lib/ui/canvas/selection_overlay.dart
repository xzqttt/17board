import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
import '../../models/board_item.dart';
import '../theme/board_theme.dart';
import '../toolbar/frosted_pill.dart';

class StrokeSelectionOverlay extends StatefulWidget {
  const StrokeSelectionOverlay({
    super.key,
    required this.controller,
    required this.viewport,
  });

  final BoardController controller;
  final ViewportController viewport;

  @override
  State<StrokeSelectionOverlay> createState() => _StrokeSelectionOverlayState();
}

enum _DragHandle {
  body,
  topLeft,
  topCenter,
  topRight,
  rightCenter,
  bottomRight,
  bottomCenter,
  bottomLeft,
  leftCenter,
  rotate,
  anchorTop,
  anchorRight,
  anchorBottom,
  anchorLeft,
}

class _StrokeSelectionOverlayState extends State<StrokeSelectionOverlay> {
  _DragHandle? _dragging;
  Offset _dragStartWorld = Offset.zero;
  Offset _scalePivot = Offset.zero;
  double _startDist = 1.0;
  double _startAngle = 0.0;
  Rect _initialItemRect = Rect.zero;
  double _activeRotationDeg = 0.0;
  String? _connectorSourceId;
  AnchorSide? _connectorSourceSide;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  AnchorSide? _sideForHandle(_DragHandle handle) => switch (handle) {
        _DragHandle.anchorTop => AnchorSide.top,
        _DragHandle.anchorRight => AnchorSide.right,
        _DragHandle.anchorBottom => AnchorSide.bottom,
        _DragHandle.anchorLeft => AnchorSide.left,
        _ => null,
      };

  void _startDrag(
    _DragHandle handle,
    Offset globalPos,
    Rect worldBounds, {
    BoardItem? singleItem,
  }) {
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(globalPos);
    final world = _vp.screenToWorld(local);
    _dragging = handle;
    _dragStartWorld = world;

    final side = _sideForHandle(handle);
    if (side != null && singleItem != null) {
      final anchorPos = singleItem.anchorPoint(side);
      _connectorSourceId = singleItem.id;
      _connectorSourceSide = side;
      _c.activeConnectorDraft.value = (
        start: anchorPos,
        end: world,
        startItemId: singleItem.id,
        startAnchor: side,
        targetItemId: null,
        targetAnchor: null,
      );
      return;
    }

    if (handle == _DragHandle.rotate && singleItem != null) {
      _scalePivot = singleItem.center;
      _startAngle = math.atan2(world.dy - _scalePivot.dy, world.dx - _scalePivot.dx);
      _activeRotationDeg = singleItem.rotation * 180.0 / math.pi;
      _c.beginSelectionTransform();
      return;
    }

    if (singleItem != null && singleItem is! ConnectorItem) {
      _initialItemRect = singleItem.rect;
    } else {
      _initialItemRect = worldBounds;
    }

    if (handle != _DragHandle.body) {
      _scalePivot = switch (handle) {
        _DragHandle.topLeft => worldBounds.bottomRight,
        _DragHandle.topRight => worldBounds.bottomLeft,
        _DragHandle.bottomLeft => worldBounds.topRight,
        _DragHandle.bottomRight => worldBounds.topLeft,
        _ => worldBounds.center,
      };
      _startDist = math.max(8.0, (world - _scalePivot).distance);
    }
    _c.beginSelectionTransform();
  }

  void _updateDrag(Offset globalPos, {BoardItem? singleItem}) {
    final handle = _dragging;
    if (handle == null) return;
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(globalPos);
    final world = _vp.screenToWorld(local);

    if (_sideForHandle(handle) != null && _connectorSourceId != null) {
      final draft = _c.activeConnectorDraft.value;
      if (draft != null) {
        final target = _c.findNearestAnchor(
          world,
          radius: 36.0 / _vp.scale.clamp(0.4, 2.5),
          excludeItemId: _connectorSourceId,
        );
        _c.activeConnectorDraft.value = (
          start: draft.start,
          end: target?.point ?? world,
          startItemId: _connectorSourceId,
          startAnchor: _connectorSourceSide,
          targetItemId: target?.itemId,
          targetAnchor: target?.side,
        );
      }
      return;
    }

    if (handle == _DragHandle.rotate && singleItem != null) {
      final angle = math.atan2(world.dy - _scalePivot.dy, world.dx - _scalePivot.dx);
      var deltaRad = angle - _startAngle;
      // Gently snap near 0 / 45 / 90 degree angles.
      final total = singleItem.rotation + deltaRad;
      const snapStep = math.pi / 4.0;
      final snapped = (total / snapStep).round() * snapStep;
      if ((total - snapped).abs() < 4.0 * math.pi / 180.0) {
        deltaRad = snapped - singleItem.rotation;
      }
      _activeRotationDeg = (singleItem.rotation + deltaRad) * 180.0 / math.pi;
      _c.updateSelectionTransform(rotationDelta: deltaRad, pivot: _scalePivot);
      return;
    }

    if (handle == _DragHandle.body) {
      final vpRect = _vp.visibleWorldRect(MediaQuery.sizeOf(context));
      _c.updateSelectionTransform(
        delta: world - _dragStartWorld,
        enableSnap: true,
        viewportWorldRect: vpRect,
      );
      return;
    }

    // Single non-rotated item supports crisp 8-point edge/corner resize.
    if (singleItem != null &&
        singleItem is! ConnectorItem &&
        singleItem.rotation.abs() < 1e-4) {
      final d = world - _dragStartWorld;
      var l = _initialItemRect.left;
      var t = _initialItemRect.top;
      var r = _initialItemRect.right;
      var b = _initialItemRect.bottom;
      if (handle == _DragHandle.topLeft ||
          handle == _DragHandle.leftCenter ||
          handle == _DragHandle.bottomLeft) {
        l = math.min(r - 28.0, l + d.dx);
      }
      if (handle == _DragHandle.topRight ||
          handle == _DragHandle.rightCenter ||
          handle == _DragHandle.bottomRight) {
        r = math.max(l + 28.0, r + d.dx);
      }
      if (handle == _DragHandle.topLeft ||
          handle == _DragHandle.topCenter ||
          handle == _DragHandle.topRight) {
        t = math.min(b - 28.0, t + d.dy);
      }
      if (handle == _DragHandle.bottomLeft ||
          handle == _DragHandle.bottomCenter ||
          handle == _DragHandle.bottomRight) {
        b = math.max(t + 28.0, b + d.dy);
      }
      _c.updateSelectionTransform(resizeRect: Rect.fromLTRB(l, t, r, b));
      return;
    }

    // Multi-selection / strokes-only proportional corner scaling.
    final dist = math.max(4.0, (world - _scalePivot).distance);
    final scale = (dist / _startDist).clamp(0.25, 4.0);
    _c.updateSelectionTransform(scale: scale, pivot: _scalePivot);
  }

  void _endDrag() {
    final handle = _dragging;
    if (handle == null) return;
    _dragging = null;

    if (_sideForHandle(handle) != null) {
      final draft = _c.activeConnectorDraft.value;
      _c.activeConnectorDraft.value = null;
      _connectorSourceId = null;
      _connectorSourceSide = null;
      if (draft != null && (draft.end - draft.start).distance > 16.0) {
        _c.addConnector(
          start: draft.start,
          end: draft.end,
          startItemId: draft.startItemId,
          startAnchor: draft.startAnchor,
          endItemId: draft.targetItemId,
          endAnchor: draft.targetAnchor,
        );
      }
      return;
    }
    _c.endSelectionTransform();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _vp]),
      builder: (context, _) {
        if (_c.editingItemId != null) {
          return const SizedBox.shrink();
        }
        final worldBounds = _c.selectionBounds;
        if (worldBounds == null || !_c.hasSelection) {
          return const SizedBox.shrink();
        }
        final dark = _c.document.darkCanvas;
        final accent = BoardTheme.accent(dark);
        final single = _c.singleSelectedItem;
        final isLockedSingle = single != null && single.locked;

        final topLeft = _vp.worldToScreen(worldBounds.topLeft);
        final bottomRight = _vp.worldToScreen(worldBounds.bottomRight);
        final screenRect = Rect.fromPoints(topLeft, bottomRight).inflate(10.0);
        final screenSize = MediaQuery.sizeOf(context);

        final toolbarTop = screenRect.top > 108.0
            ? screenRect.top - 56.0
            : math.min(screenSize.height - 134.0, screenRect.bottom + 14.0);

        return Stack(
          children: [
            // Bounding box & drag/double-tap body.
            Positioned(
              left: screenRect.left,
              top: screenRect.top,
              width: math.max(18.0, screenRect.width),
              height: math.max(18.0, screenRect.height),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onDoubleTap: single != null && single is! ImageItem && !single.locked
                    ? () => _c.beginEditingItem(single.id)
                    : null,
                onPanStart: isLockedSingle
                    ? null
                    : (d) => _startDrag(
                          _DragHandle.body,
                          d.globalPosition,
                          worldBounds,
                          singleItem: single,
                        ),
                onPanUpdate: isLockedSingle
                    ? null
                    : (d) => _updateDrag(d.globalPosition, singleItem: single),
                onPanEnd: isLockedSingle ? null : (_) => _endDrag(),
                onPanCancel: isLockedSingle ? null : _endDrag,
                child: CustomPaint(
                  painter: _DashedBoxPainter(
                    color: isLockedSingle ? const Color(0xFF8E8E93) : accent,
                  ),
                ),
              ),
            ),

            // Corner resize handles (unlocked).
            if (!isLockedSingle) ...[
              _buildResizeHandle(screenRect.topLeft, _DragHandle.topLeft, worldBounds, accent, dark, single),
              _buildResizeHandle(screenRect.topRight, _DragHandle.topRight, worldBounds, accent, dark, single),
              _buildResizeHandle(screenRect.bottomLeft, _DragHandle.bottomLeft, worldBounds, accent, dark, single),
              _buildResizeHandle(screenRect.bottomRight, _DragHandle.bottomRight, worldBounds, accent, dark, single),
            ],

            // Midpoint edge handles + rotation + connector anchor dots for single non-connector item.
            if (single != null && single is! ConnectorItem && !single.locked) ...[
              if (single.rotation.abs() < 1e-4) ...[
                _buildResizeHandle(screenRect.topCenter, _DragHandle.topCenter, worldBounds, accent, dark, single),
                _buildResizeHandle(screenRect.centerRight, _DragHandle.rightCenter, worldBounds, accent, dark, single),
                _buildResizeHandle(screenRect.bottomCenter, _DragHandle.bottomCenter, worldBounds, accent, dark, single),
                _buildResizeHandle(screenRect.centerLeft, _DragHandle.leftCenter, worldBounds, accent, dark, single),
              ],
              // Bottom rotation handle.
              _buildRotationHandle(
                Offset(screenRect.center.dx, screenRect.bottom + 26.0),
                worldBounds,
                single,
                accent,
                dark,
              ),
              // Live rotation angle pill while rotating.
              if (_dragging == _DragHandle.rotate)
                Positioned(
                  left: screenRect.center.dx - 28,
                  top: screenRect.bottom + 46.0,
                  child: FrostedPill(
                    dark: dark,
                    borderRadius: 12,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    child: Text(
                      '${_activeRotationDeg.round()}°',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: BoardTheme.chromeInk(dark),
                      ),
                    ),
                  ),
                ),
              // 4 drag-to-connect anchor handles.
              _buildAnchorDot(_vp.worldToScreen(single.anchorPoint(AnchorSide.top)) + const Offset(0, -18), _DragHandle.anchorTop, worldBounds, single, accent),
              _buildAnchorDot(_vp.worldToScreen(single.anchorPoint(AnchorSide.right)) + const Offset(18, 0), _DragHandle.anchorRight, worldBounds, single, accent),
              _buildAnchorDot(_vp.worldToScreen(single.anchorPoint(AnchorSide.bottom)) + const Offset(0, 18), _DragHandle.anchorBottom, worldBounds, single, accent),
              _buildAnchorDot(_vp.worldToScreen(single.anchorPoint(AnchorSide.left)) + const Offset(-18, 0), _DragHandle.anchorLeft, worldBounds, single, accent),
            ],

            // Context-sensitive floating format & action pill.
            Positioned(
              left: 12,
              right: 12,
              top: toolbarTop,
              child: Center(
                child: _buildFormatPill(single: single, dark: dark, isLockedSingle: isLockedSingle),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFormatPill({
    required BoardItem? single,
    required bool dark,
    required bool isLockedSingle,
  }) {
    final ink = BoardTheme.chromeInk(dark);
    final accent = BoardTheme.accent(dark);

    if (isLockedSingle) {
      return FrostedPill(
        dark: dark,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_rounded, size: 15, color: ink),
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: _c.toggleLockSelection,
              child: Text('解锁', style: TextStyle(fontSize: 13, color: accent)),
            ),
          ],
        ),
      );
    }

    final multiItems = _c.selectedItemIds.length >= 2;
    final hasAnyGrouped = _c.selectedItemIds
        .any((id) => _c.itemById(id)?.groupId != null);

    return FrostedPill(
      dark: dark,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Color dots contextual to selection type.
            if (single is StickyNoteItem) ...[
              for (final color in stickyPalette.take(5))
                _dot(color, single.colorValue == color, accent, () {
                  _c.updateSelectedItemStyle(colorValue: color);
                }),
              _divider(dark),
              _fontButtons(single.fontSize, single.bold, ink, accent),
            ] else if (single is TextItem) ...[
              for (final color in _c.quickPalette.take(4))
                _dot(color, single.colorValue == color, accent, () {
                  _c.updateSelectedItemStyle(textColorValue: color);
                }),
              _divider(dark),
              _fontButtons(single.fontSize, single.bold, ink, accent),
            ] else if (single is ShapeItem) ...[
              for (final color in _c.quickPalette.take(4))
                _dot(color, single.strokeColorValue == color, accent, () {
                  _c.updateSelectedItemStyle(
                    strokeColorValue: color,
                    colorValue: (color & 0x00FFFFFF) | 0x24000000,
                  );
                }),
              _divider(dark),
              _fontButtons(single.fontSize, single.bold, ink, accent),
            ] else if (single is ConnectorItem) ...[
              for (final color in _c.quickPalette.take(3))
                _dot(color, single.strokeColorValue == color, accent, () {
                  _c.updateSelectedItemStyle(strokeColorValue: color);
                }),
              _divider(dark),
              _miniIconBtn(
                tooltip: '切换连线样式',
                icon: single.style == ConnectorStyle.curved
                    ? Icons.gesture_rounded
                    : (single.style == ConnectorStyle.elbow
                        ? Icons.turn_right_rounded
                        : Icons.horizontal_rule_rounded),
                color: ink,
                onTap: () {
                  final next = switch (single.style) {
                    ConnectorStyle.straight => ConnectorStyle.elbow,
                    ConnectorStyle.elbow => ConnectorStyle.curved,
                    ConnectorStyle.curved => ConnectorStyle.straight,
                  };
                  _c.updateSelectedItemStyle(connectorStyle: next);
                },
              ),
              _miniIconBtn(
                tooltip: '切换箭头',
                icon: single.endCap == ConnectorEndpointStyle.arrow
                    ? Icons.arrow_right_alt_rounded
                    : (single.endCap == ConnectorEndpointStyle.dot
                        ? Icons.circle
                        : Icons.remove_rounded),
                color: ink,
                onTap: () {
                  final next = switch (single.endCap) {
                    ConnectorEndpointStyle.arrow => ConnectorEndpointStyle.dot,
                    ConnectorEndpointStyle.dot => ConnectorEndpointStyle.none,
                    ConnectorEndpointStyle.none => ConnectorEndpointStyle.arrow,
                  };
                  _c.updateSelectedItemStyle(endCap: next);
                },
              ),
            ] else if (single is ImageItem) ...[
              _miniIconBtn(
                tooltip: '切换圆角',
                icon: Icons.rounded_corner_rounded,
                color: single.cornerRadius > 0 ? accent : ink,
                onTap: () {
                  final next = single.cornerRadius < 6
                      ? 12.0
                      : (single.cornerRadius < 20 ? 28.0 : 0.0);
                  _c.updateSelectedItemStyle(cornerRadius: next);
                },
              ),
              _miniIconBtn(
                tooltip: single.borderColorValue != null ? '关闭边框' : '添加边框',
                icon: Icons.border_outer_rounded,
                color: single.borderColorValue != null ? accent : ink,
                onTap: () {
                  if (single.borderColorValue != null) {
                    _c.updateSelectedItemStyle(clearBorder: true);
                  } else {
                    _c.updateSelectedItemStyle(
                      borderColorValue: dark ? 0x55FFFFFF : 0x33000000,
                    );
                  }
                },
              ),
              _miniIconBtn(
                tooltip: single.shadow ? '关闭阴影' : '开启阴影',
                icon: Icons.blur_on_rounded,
                color: single.shadow ? accent : ink,
                onTap: () => _c.updateSelectedItemStyle(shadow: !single.shadow),
              ),
              _miniIconBtn(
                tooltip: '还原原始比例',
                icon: Icons.aspect_ratio_rounded,
                color: ink,
                onTap: () => _c.updateSelectedItemStyle(resetAspectRatio: true),
              ),
            ] else if (_c.selectedStrokeIds.isNotEmpty) ...[
              for (final color in _c.quickPalette.take(3))
                _dot(color, false, accent, () => _c.recolorSelection(color)),
            ],

            if (multiItems) ...[
              _miniIconBtn(
                tooltip: '左对齐',
                icon: Icons.align_horizontal_left_rounded,
                color: ink,
                onTap: () => _c.alignSelection('left'),
              ),
              _miniIconBtn(
                tooltip: '水平居中',
                icon: Icons.align_horizontal_center_rounded,
                color: ink,
                onTap: () => _c.alignSelection('centerH'),
              ),
              _miniIconBtn(
                tooltip: '顶对齐',
                icon: Icons.align_vertical_top_rounded,
                color: ink,
                onTap: () => _c.alignSelection('top'),
              ),
              _miniIconBtn(
                tooltip: hasAnyGrouped ? '取消组合' : '组合',
                icon: hasAnyGrouped ? Icons.layers_clear_rounded : Icons.layers_rounded,
                color: ink,
                onTap: hasAnyGrouped ? _c.ungroupSelection : _c.groupSelection,
              ),
            ],

            if (_c.selectedItemIds.isNotEmpty) ...[
              _divider(dark),
              _miniIconBtn(
                tooltip: '置于顶层',
                icon: Icons.flip_to_front_rounded,
                color: ink,
                onTap: _c.bringSelectionToFront,
              ),
              _miniIconBtn(
                tooltip: '置于底层',
                icon: Icons.flip_to_back_rounded,
                color: ink,
                onTap: _c.sendSelectionToBack,
              ),
              _miniIconBtn(
                tooltip: '锁定',
                icon: Icons.lock_outline_rounded,
                color: ink,
                onTap: _c.toggleLockSelection,
              ),
            ],

            _divider(dark),
            _miniIconBtn(
              tooltip: '复制',
              icon: Icons.copy_rounded,
              color: ink,
              onTap: _c.duplicateSelection,
            ),
            _miniIconBtn(
              tooltip: '删除',
              icon: Icons.delete_outline_rounded,
              color: BoardTheme.dangerRed,
              onTap: _c.deleteSelection,
            ),
          ],
        ),
      ),
    );
  }

  Widget _fontButtons(double currentSize, bool bold, Color ink, Color accent) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _miniIconBtn(
          tooltip: '缩小字号',
          icon: Icons.remove_rounded,
          color: ink,
          onTap: () => _c.updateSelectedItemStyle(fontSize: currentSize - 2),
        ),
        Text(
          '${currentSize.round()}',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ink),
        ),
        _miniIconBtn(
          tooltip: '放大字号',
          icon: Icons.add_rounded,
          color: ink,
          onTap: () => _c.updateSelectedItemStyle(fontSize: currentSize + 2),
        ),
        _miniIconBtn(
          tooltip: '加粗',
          icon: Icons.format_bold_rounded,
          color: bold ? accent : ink,
          onTap: () => _c.updateSelectedItemStyle(bold: !bold),
        ),
      ],
    );
  }

  Widget _dot(int colorVal, bool selected, Color accent, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        margin: const EdgeInsets.symmetric(horizontal: 2.5),
        padding: EdgeInsets.all(selected ? 2 : 0),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: selected ? Border.all(color: accent, width: 1.6) : null,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color(colorVal),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.black.withValues(alpha: 0.16),
              width: 0.8,
            ),
          ),
        ),
      ),
    );
  }

  Widget _divider(bool dark) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      color: BoardTheme.chromeBorder(dark),
    );
  }

  Widget _miniIconBtn({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      padding: EdgeInsets.zero,
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: 17.5, color: color),
    );
  }

  Widget _buildResizeHandle(
    Offset screenPos,
    _DragHandle handle,
    Rect worldBounds,
    Color accent,
    bool dark,
    BoardItem? singleItem,
  ) {
    return Positioned(
      left: screenPos.dx - 13,
      top: screenPos.dy - 13,
      width: 26,
      height: 26,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _startDrag(
          handle,
          d.globalPosition,
          worldBounds,
          singleItem: singleItem,
        ),
        onPanUpdate: (d) => _updateDrag(d.globalPosition, singleItem: singleItem),
        onPanEnd: (_) => _endDrag(),
        onPanCancel: _endDrag,
        child: Center(
          child: Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF1E2025) : Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: accent, width: 2.0),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRotationHandle(
    Offset screenPos,
    Rect worldBounds,
    BoardItem singleItem,
    Color accent,
    bool dark,
  ) {
    return Positioned(
      left: screenPos.dx - 15,
      top: screenPos.dy - 15,
      width: 30,
      height: 30,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _startDrag(
          _DragHandle.rotate,
          d.globalPosition,
          worldBounds,
          singleItem: singleItem,
        ),
        onPanUpdate: (d) => _updateDrag(d.globalPosition, singleItem: singleItem),
        onPanEnd: (_) => _endDrag(),
        onPanCancel: _endDrag,
        child: Center(
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF23252B) : Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: accent, width: 1.5),
              boxShadow: const [
                BoxShadow(color: Color(0x24000000), blurRadius: 4, offset: Offset(0, 1)),
              ],
            ),
            child: Icon(Icons.rotate_right_rounded, size: 14, color: accent),
          ),
        ),
      ),
    );
  }

  Widget _buildAnchorDot(
    Offset screenPos,
    _DragHandle handle,
    Rect worldBounds,
    BoardItem singleItem,
    Color accent,
  ) {
    return Positioned(
      left: screenPos.dx - 12,
      top: screenPos.dy - 12,
      width: 24,
      height: 24,
      child: Tooltip(
        message: '拖动创建连线',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _startDrag(
            handle,
            d.globalPosition,
            worldBounds,
            singleItem: singleItem,
          ),
          onPanUpdate: (d) => _updateDrag(d.globalPosition, singleItem: singleItem),
          onPanEnd: (_) => _endDrag(),
          onPanCancel: _endDrag,
          child: Center(
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.85),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBoxPainter extends CustomPainter {
  _DashedBoxPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()
        ..color = color.withValues(alpha: 0.05)
        ..style = PaintingStyle.fill,
    );

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        final next = math.min(d + 6.0, metric.length);
        canvas.drawPath(metric.extractPath(d, next), stroke);
        d = next + 4.0;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBoxPainter oldDelegate) =>
      oldDelegate.color != color;
}
