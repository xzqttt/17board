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
  });

  final BoardController controller;
  final bool isCompact;
  final ValueChanged<CanvasTool> onToolTapped;
  final VoidCallback onPaletteButtonTapped;

  static const List<CanvasTool> _tools = [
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
        horizontal: isCompact ? 8 : 14,
        vertical: isCompact ? 4 : 6,
      ),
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
            SizedBox(width: isCompact ? 2 : 6),
          ],
          Container(
            width: 1,
            height: 26,
            margin: EdgeInsets.symmetric(horizontal: isCompact ? 6 : 10),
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
        CanvasTool.pen => '钢笔 (1)',
        CanvasTool.marker => '马克笔 (2)',
        CanvasTool.highlighter => '荧光笔 (3)',
        CanvasTool.pencil => '铅笔 (4)',
        CanvasTool.eraser => '橡皮擦 (E)',
        CanvasTool.lasso => '套索 (L)',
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
          width: compact ? 38 : 44,
          height: compact ? 42 : 46,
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
