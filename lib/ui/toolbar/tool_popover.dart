import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/stroke.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';

/// Compact popover anchored above the dock for stroke width, opacity, eraser mode, or extended palette.
class ToolPopover extends StatelessWidget {
  const ToolPopover({
    super.key,
    required this.controller,
    required this.showPaletteOnly,
    required this.onClose,
  });

  final BoardController controller;
  final bool showPaletteOnly;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final muted = BoardTheme.chromeMutedInk(dark);
    final accent = BoardTheme.accent(dark);

    if (showPaletteOnly) {
      return FrostedPill(
        dark: dark,
        borderRadius: 22,
        padding: const EdgeInsets.all(14),
        child: SizedBox(
          width: 248,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '墨水颜色',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: muted,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final colorVal in BoardController.extendedPalette)
                    _ColorSwatchDot(
                      color: Color(colorVal),
                      selected: controller.colorValue == colorVal,
                      dark: dark,
                      size: 32,
                      onTap: () {
                        controller.setColor(colorVal);
                        onClose();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final tool = controller.activeTool;
    final isEraser = tool == CanvasTool.eraser;
    final isHighlighter = tool == CanvasTool.highlighter;
    final minSize = isEraser
        ? 6.0
        : (isHighlighter ? 8.0 : 1.0);
    final maxSize = isEraser
        ? 64.0
        : (isHighlighter ? 48.0 : 28.0);
    final currentSize = controller.activeStrokeSize.clamp(minSize, maxSize);
    final previewDiameter = isEraser
        ? currentSize.clamp(10.0, 34.0)
        : currentSize.clamp(4.0, 30.0);

    return FrostedPill(
      dark: dark,
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: SizedBox(
        width: 244,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  _toolLabel(tool),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                const Spacer(),
                Text(
                  '${currentSize.toStringAsFixed(currentSize < 10 ? 1 : 0)} pt',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: Container(
                      width: previewDiameter,
                      height: previewDiameter,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isEraser
                            ? Colors.transparent
                            : Color(controller.colorValue).withValues(
                                alpha: isHighlighter
                                    ? controller.activeStrokeOpacity
                                    : 1.0,
                              ),
                        border: isEraser
                            ? Border.all(color: ink, width: 1.5)
                            : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: accent,
                      inactiveTrackColor: BoardTheme.chromeBorder(dark),
                      thumbColor: Colors.white,
                      trackHeight: 3.5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 9),
                    ),
                    child: Slider(
                      value: currentSize,
                      min: minSize,
                      max: maxSize,
                      onChanged: controller.setActiveSize,
                    ),
                  ),
                ),
              ],
            ),
            if (isHighlighter) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('透明度', style: TextStyle(fontSize: 12, color: muted)),
                  const Spacer(),
                  Text(
                    '${(controller.activeStrokeOpacity * 100).round()}%',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Color(controller.colorValue),
                  inactiveTrackColor: BoardTheme.chromeBorder(dark),
                  thumbColor: Colors.white,
                  trackHeight: 3.5,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 8),
                ),
                child: Slider(
                  value: controller.activeStrokeOpacity.clamp(0.14, 0.55),
                  min: 0.14,
                  max: 0.55,
                  onChanged: controller.setActiveOpacity,
                ),
              ),
            ],
            if (isEraser) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: BoardTheme.chromeHover(dark),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    _SegmentOption(
                      label: '局部擦',
                      selected: controller.eraserMode == EraserMode.precision,
                      dark: dark,
                      onTap: () => controller.setEraserMode(EraserMode.precision),
                    ),
                    _SegmentOption(
                      label: '整笔擦',
                      selected: controller.eraserMode == EraserMode.object,
                      dark: dark,
                      onTap: () => controller.setEraserMode(EraserMode.object),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _toolLabel(CanvasTool tool) => switch (tool) {
        CanvasTool.select => '选择',
        CanvasTool.hand => '浏览',
        CanvasTool.pen => '钢笔',
        CanvasTool.marker => '马克笔',
        CanvasTool.highlighter => '荧光笔',
        CanvasTool.pencil => '铅笔',
        CanvasTool.eraser => '橡皮擦',
        CanvasTool.lasso => '套索',
        CanvasTool.stickyNote => '便签',
        CanvasTool.text => '文本',
        CanvasTool.shape => '图形',
        CanvasTool.connector => '连线',
      };
}

class _SegmentOption extends StatelessWidget {
  const _SegmentOption({
    required this.label,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? (dark ? const Color(0xFF33363E) : Colors.white)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? BoardTheme.chromeInk(dark)
                  : BoardTheme.chromeMutedInk(dark),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchDot extends StatelessWidget {
  const _ColorSwatchDot({
    required this.color,
    required this.selected,
    required this.dark,
    required this.size,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final bool dark;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = BoardTheme.accent(dark);
    final isVeryLight = color.computeLuminance() > 0.85;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(selected ? 2.5 : 0),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: selected ? Border.all(color: accent, width: 2.0) : null,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: isVeryLight
                ? Border.all(color: const Color(0x33000000), width: 1.0)
                : null,
          ),
        ),
      ),
    );
  }
}
