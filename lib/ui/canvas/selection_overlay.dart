import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../engine/viewport_controller.dart';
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

enum _DragHandle { body, topLeft, topRight, bottomLeft, bottomRight }

class _StrokeSelectionOverlayState extends State<StrokeSelectionOverlay> {
  _DragHandle? _dragging;
  Offset _dragStartWorld = Offset.zero;
  Offset _scalePivot = Offset.zero;
  double _startDist = 1.0;

  BoardController get _c => widget.controller;
  ViewportController get _vp => widget.viewport;

  void _startDrag(_DragHandle handle, Offset globalPos, Rect worldBounds) {
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(globalPos);
    final world = _vp.screenToWorld(local);
    _dragging = handle;
    _dragStartWorld = world;
    if (handle != _DragHandle.body) {
      _scalePivot = switch (handle) {
        _DragHandle.topLeft => worldBounds.bottomRight,
        _DragHandle.topRight => worldBounds.bottomLeft,
        _DragHandle.bottomLeft => worldBounds.topRight,
        _DragHandle.bottomRight => worldBounds.topLeft,
        _DragHandle.body => worldBounds.center,
      };
      _startDist = math.max(8.0, (world - _scalePivot).distance);
    }
    _c.beginSelectionTransform();
  }

  void _updateDrag(Offset globalPos) {
    final handle = _dragging;
    if (handle == null) return;
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(globalPos);
    final world = _vp.screenToWorld(local);
    if (handle == _DragHandle.body) {
      _c.updateSelectionTransform(delta: world - _dragStartWorld);
    } else {
      final dist = math.max(4.0, (world - _scalePivot).distance);
      final scale = (dist / _startDist).clamp(0.25, 4.0);
      _c.updateSelectionTransform(scale: scale, pivot: _scalePivot);
    }
  }

  void _endDrag() {
    if (_dragging == null) return;
    _dragging = null;
    _c.endSelectionTransform();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _vp]),
      builder: (context, _) {
        final worldBounds = _c.selectionBounds;
        if (worldBounds == null || _c.selectedStrokeIds.isEmpty) {
          return const SizedBox.shrink();
        }
        final dark = _c.document.darkCanvas;
        final accent = BoardTheme.accent(dark);

        final topLeft = _vp.worldToScreen(worldBounds.topLeft);
        final bottomRight = _vp.worldToScreen(worldBounds.bottomRight);
        final screenRect = Rect.fromPoints(topLeft, bottomRight).inflate(10.0);

        final screenSize = MediaQuery.sizeOf(context);
        const double toolbarWidth = 228.0;
        final double toolbarLeft = (screenRect.center.dx - toolbarWidth * 0.5)
            .clamp(12.0, math.max(12.0, screenSize.width - toolbarWidth - 12.0))
            .toDouble();
        final showAbove = screenRect.top > 96.0;
        final double toolbarTop = showAbove
            ? screenRect.top - 52.0
            : math.min(screenSize.height - 130.0, screenRect.bottom + 12.0);

        return Stack(
          children: [
            Positioned(
              left: screenRect.left,
              top: screenRect.top,
              width: math.max(16.0, screenRect.width),
              height: math.max(16.0, screenRect.height),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (d) =>
                    _startDrag(_DragHandle.body, d.globalPosition, worldBounds),
                onPanUpdate: (d) => _updateDrag(d.globalPosition),
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
                child: CustomPaint(
                  painter: _DashedBoxPainter(color: accent),
                ),
              ),
            ),
            // Corner resize handles.
            _buildHandle(
              screenRect.topLeft,
              _DragHandle.topLeft,
              worldBounds,
              accent,
              dark,
            ),
            _buildHandle(
              screenRect.topRight,
              _DragHandle.topRight,
              worldBounds,
              accent,
              dark,
            ),
            _buildHandle(
              screenRect.bottomLeft,
              _DragHandle.bottomLeft,
              worldBounds,
              accent,
              dark,
            ),
            _buildHandle(
              screenRect.bottomRight,
              _DragHandle.bottomRight,
              worldBounds,
              accent,
              dark,
            ),
            // Floating action pill (recolor / duplicate / delete).
            Positioned(
              left: toolbarLeft,
              top: toolbarTop,
              child: FrostedPill(
                dark: dark,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final color in _c.quickPalette.take(3))
                      GestureDetector(
                        onTap: () => _c.recolorSelection(color),
                        child: Container(
                          width: 18,
                          height: 18,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: Color(color),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.7),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    Container(
                      width: 1,
                      height: 18,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      color: BoardTheme.chromeBorder(dark),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      tooltip: '复制',
                      onPressed: _c.duplicateSelection,
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 18,
                        color: BoardTheme.chromeInk(dark),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      tooltip: '删除',
                      onPressed: _c.deleteSelection,
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 19,
                        color: BoardTheme.dangerRed,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHandle(
    Offset screenPos,
    _DragHandle handle,
    Rect worldBounds,
    Color accent,
    bool dark,
  ) {
    return Positioned(
      left: screenPos.dx - 13,
      top: screenPos.dy - 13,
      width: 26,
      height: 26,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _startDrag(handle, d.globalPosition, worldBounds),
        onPanUpdate: (d) => _updateDrag(d.globalPosition),
        onPanEnd: (_) => _endDrag(),
        onPanCancel: _endDrag,
        child: Center(
          child: Container(
            width: 12,
            height: 12,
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
}

class _DashedBoxPainter extends CustomPainter {
  _DashedBoxPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.05)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      fill,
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
