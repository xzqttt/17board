import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/stroke.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';
import 'tool_icons.dart';

class FloatingDock extends StatelessWidget {
  const FloatingDock({
    super.key,
    required this.controller,
    required this.isCompact,
    required this.onToolTapped,
    required this.onPaletteButtonTapped,
    this.onDoneMarkup,
  });

  final BoardController controller;
  final bool isCompact;
  final ValueChanged<CanvasTool> onToolTapped;
  final VoidCallback onPaletteButtonTapped;
  final VoidCallback? onDoneMarkup;

  static const List<CanvasTool> _tools = [
    CanvasTool.select,
    CanvasTool.pen,
    CanvasTool.marker,
    CanvasTool.highlighter,
    CanvasTool.pencil,
    CanvasTool.eraser,
    CanvasTool.lasso,
  ];

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final currentColor = Color(controller.colorValue);
    final quickColors = controller.quickPalette;

    return FrostedPill(
      dark: dark,
      borderRadius: 30,
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 6 : 14,
        vertical: isCompact ? 4 : 6,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final tool in _tools) ...[
              _DockToolButton(
                tool: tool,
                selected: controller.activeTool == tool,
                inkColor: currentColor,
                dark: dark,
                compact: isCompact,
                onTap: () => onToolTapped(tool),
              ),
              SizedBox(width: isCompact ? 1 : 6),
            ],
            Container(
              width: 1,
              height: 26,
              margin: EdgeInsets.symmetric(horizontal: isCompact ? 3 : 10),
              color: BoardTheme.chromeBorder(dark),
            ),
            if (isCompact)
              _PaletteTriggerDot(
                color: currentColor,
                dark: dark,
                onTap: onPaletteButtonTapped,
              )
            else ...[
              for (final colorVal in quickColors) ...[
                _QuickColorDot(
                  color: Color(colorVal),
                  selected: controller.colorValue == colorVal,
                  dark: dark,
                  onTap: () => controller.setColor(colorVal),
                ),
                const SizedBox(width: 8),
              ],
              _RainbowWheelButton(
                dark: dark,
                selected: !quickColors.contains(controller.colorValue),
                currentColor: currentColor,
                onTap: onPaletteButtonTapped,
              ),
            ],
            if (onDoneMarkup != null) ...[
              const SizedBox(width: 4),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(38, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onDoneMarkup,
                child: Text(
                  '完成',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: BoardTheme.accent(dark),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Minimal bottom pill for view-first mobile browsing (iPhone / Android Phone).
class PhoneBrowseBar extends StatelessWidget {
  const PhoneBrowseBar({
    super.key,
    required this.dark,
    required this.onEnterMarkup,
    required this.onQuickInsert,
    required this.onFitContent,
    this.onOpenScenes,
    this.sceneCount = 0,
  });

  final bool dark;
  final VoidCallback onEnterMarkup;
  final VoidCallback onQuickInsert;
  final VoidCallback onFitContent;
  final VoidCallback? onOpenScenes;
  final int sceneCount;

  @override
  Widget build(BuildContext context) {
    final ink = BoardTheme.chromeInk(dark);
    final accent = BoardTheme.accent(dark);

    return FrostedPill(
      dark: dark,
      borderRadius: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onEnterMarkup,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.draw_outlined, size: 18, color: accent),
                  const SizedBox(width: 6),
                  Text(
                    '标注',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: BoardTheme.chromeBorder(dark),
          ),
          IconButton(
            tooltip: '插入便签 / 文字 / 图片',
            visualDensity: VisualDensity.compact,
            onPressed: onQuickInsert,
            icon: Icon(Icons.add_box_outlined, size: 20, color: ink),
          ),
          if (onOpenScenes != null)
            IconButton(
              tooltip: sceneCount > 0 ? '场景导航 ($sceneCount)' : '场景导航',
              visualDensity: VisualDensity.compact,
              onPressed: onOpenScenes,
              icon: Icon(
                Icons.slideshow_rounded,
                size: 20,
                color: sceneCount > 0 ? accent : ink,
              ),
            ),
          IconButton(
            tooltip: '适应全部内容',
            visualDensity: VisualDensity.compact,
            onPressed: onFitContent,
            icon: Icon(Icons.fit_screen_rounded, size: 20, color: ink),
          ),
        ],
      ),
    );
  }
}

class _DockToolButton extends StatelessWidget {
  const _DockToolButton({
    required this.tool,
    required this.selected,
    required this.inkColor,
    required this.dark,
    required this.compact,
    required this.onTap,
  });

  final CanvasTool tool;
  final bool selected;
  final Color inkColor;
  final bool dark;
  final bool compact;
  final VoidCallback onTap;

  String get _tooltip => switch (tool) {
        CanvasTool.select => '选择 (V)',
        CanvasTool.hand => '浏览 (H)',
        CanvasTool.pen => '钢笔 (1)',
        CanvasTool.marker => '马克笔 (2)',
        CanvasTool.highlighter => '荧光笔 (3)',
        CanvasTool.pencil => '铅笔 (4)',
        CanvasTool.eraser => '橡皮擦 (E)',
        CanvasTool.lasso => '套索 (L)',
        CanvasTool.stickyNote => '便签 (N)',
        CanvasTool.text => '文本 (T)',
        CanvasTool.shape => '图形 (S)',
        CanvasTool.connector => '连线 (C)',
      };

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: _tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: compact ? 32 : 42,
          height: compact ? 40 : 44,
          decoration: BoxDecoration(
            color: selected ? BoardTheme.chromeHover(dark) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: ToolIcon(
            tool: tool,
            inkColor: inkColor,
            dark: dark,
            selected: selected,
            size: compact ? 23 : 26,
          ),
        ),
      ),
    );
  }
}

class _QuickColorDot extends StatelessWidget {
  const _QuickColorDot({
    required this.color,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isVeryLight = color.computeLuminance() > 0.85;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 26,
        height: 26,
        padding: EdgeInsets.all(selected ? 2.5 : 1.0),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: selected
              ? Border.all(color: BoardTheme.accent(dark), width: 1.8)
              : null,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: isVeryLight
                ? Border.all(color: const Color(0x40000000), width: 0.9)
                : null,
          ),
        ),
      ),
    );
  }
}

class _PaletteTriggerDot extends StatelessWidget {
  const _PaletteTriggerDot({
    required this.color,
    required this.dark,
    required this.onTap,
  });

  final Color color;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '颜色',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: BoardTheme.chromeBorder(dark).withValues(alpha: 0.9),
              width: 1.4,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class _RainbowWheelButton extends StatelessWidget {
  const _RainbowWheelButton({
    required this.dark,
    required this.selected,
    required this.currentColor,
    required this.onTap,
  });

  final bool dark;
  final bool selected;
  final Color currentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '更多颜色',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          padding: EdgeInsets.all(selected ? 2.5 : 0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: BoardTheme.accent(dark), width: 1.8)
                : null,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const SweepGradient(
                colors: [
                  Color(0xFFFF3B30),
                  Color(0xFFFF9500),
                  Color(0xFFFFCC00),
                  Color(0xFF34C759),
                  Color(0xFF0A84FF),
                  Color(0xFFAF52DE),
                  Color(0xFFFF3B30),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.8),
                width: 1.0,
              ),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: currentColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.0),
                      ),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}
