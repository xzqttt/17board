import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/board_item.dart';
import '../../models/stroke.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';

/// Top-center Apple Freeform-style insert capsule for Desktop & Tablet.
class FreeformInsertBar extends StatelessWidget {
  const FreeformInsertBar({
    super.key,
    required this.controller,
    required this.showInkToggle,
    required this.inkTrayOpen,
    required this.onToggleInkTray,
    required this.onOpenShapePicker,
    required this.onInsertImage,
    required this.onToggleRuler,
    required this.viewportCenterWorld,
  });

  final BoardController controller;
  final bool showInkToggle;
  final bool inkTrayOpen;
  final VoidCallback onToggleInkTray;
  final VoidCallback onOpenShapePicker;
  final VoidCallback onInsertImage;
  final VoidCallback onToggleRuler;
  final Offset Function() viewportCenterWorld;

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final accent = BoardTheme.accent(dark);
    final active = controller.activeTool;

    return FrostedPill(
      dark: dark,
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _InsertBtn(
            tooltip: '选择 / 框选 (V)',
            icon: Icons.near_me_outlined,
            color: active == CanvasTool.select ? accent : ink,
            selected: active == CanvasTool.select,
            dark: dark,
            onTap: () => controller.selectTool(CanvasTool.select),
          ),
          _InsertBtn(
            tooltip: '插入便签 (N)',
            icon: Icons.sticky_note_2_outlined,
            color: active == CanvasTool.stickyNote ? accent : ink,
            selected: active == CanvasTool.stickyNote,
            dark: dark,
            onTap: () {
              controller.addStickyNote(viewportCenterWorld());
              controller.selectTool(CanvasTool.select);
            },
          ),
          _InsertBtn(
            tooltip: '插入图形 (S)',
            icon: Icons.category_outlined,
            color: active == CanvasTool.shape ? accent : ink,
            selected: active == CanvasTool.shape,
            dark: dark,
            onTap: onOpenShapePicker,
          ),
          _InsertBtn(
            tooltip: '插入文本框 (T)',
            icon: Icons.text_fields_rounded,
            color: active == CanvasTool.text ? accent : ink,
            selected: active == CanvasTool.text,
            dark: dark,
            onTap: () {
              controller.addTextItem(
                viewportCenterWorld(),
                centerAtPosition: true,
                startEditing: true,
              );
              controller.selectTool(CanvasTool.select);
            },
          ),
          _InsertBtn(
            tooltip: '连线工具 (C)',
            icon: Icons.timeline_rounded,
            color: active == CanvasTool.connector ? accent : ink,
            selected: active == CanvasTool.connector,
            dark: dark,
            onTap: () => controller.selectTool(CanvasTool.connector),
          ),
          _InsertBtn(
            tooltip: '插入图片',
            icon: Icons.image_outlined,
            color: ink,
            selected: false,
            dark: dark,
            onTap: onInsertImage,
          ),
          _InsertBtn(
            tooltip: '直尺 (R)',
            icon: Icons.straighten_rounded,
            color: controller.rulerState.value.visible ? accent : ink,
            selected: controller.rulerState.value.visible,
            dark: dark,
            onTap: onToggleRuler,
          ),
          if (showInkToggle) ...[
            Container(
              width: 1,
              height: 20,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: BoardTheme.chromeBorder(dark),
            ),
            _InsertBtn(
              tooltip: inkTrayOpen ? '收起画笔栏' : '展开画笔栏 (P)',
              icon: Icons.draw_outlined,
              color: inkTrayOpen ? accent : ink,
              selected: inkTrayOpen,
              dark: dark,
              onTap: onToggleInkTray,
            ),
          ],
        ],
      ),
    );
  }
}

class _InsertBtn extends StatelessWidget {
  const _InsertBtn({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: selected
                ? BoardTheme.accent(dark).withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }
}

/// Compact popover listing the 8 core Freeform vector shapes.
class ShapePickerPopover extends StatelessWidget {
  const ShapePickerPopover({
    super.key,
    required this.dark,
    required this.onPick,
  });

  final bool dark;
  final ValueChanged<ShapeKind> onPick;

  static IconData _iconFor(ShapeKind kind) => switch (kind) {
        ShapeKind.rectangle => Icons.crop_square_rounded,
        ShapeKind.roundedRect => Icons.rounded_corner_rounded,
        ShapeKind.ellipse => Icons.circle_outlined,
        ShapeKind.diamond => Icons.diamond_outlined,
        ShapeKind.triangle => Icons.change_history_rounded,
        ShapeKind.star => Icons.star_outline_rounded,
        ShapeKind.arrowRight => Icons.arrow_forward_rounded,
        ShapeKind.pill => Icons.medication_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final ink = BoardTheme.chromeInk(dark);
    final muted = BoardTheme.chromeMutedInk(dark);

    return FrostedPill(
      dark: dark,
      borderRadius: 20,
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 248,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '插入图形',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: muted,
              ),
            ),
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (final kind in ShapeKind.values)
                  Tooltip(
                    message: kind.label,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onPick(kind),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: BoardTheme.chromeHover(dark),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(_iconFor(kind), size: 22, color: ink),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
