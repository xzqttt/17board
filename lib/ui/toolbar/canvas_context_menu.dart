import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/board_item.dart';
import '../theme/board_theme.dart';

Future<void> showCanvasContextMenu({
  required BuildContext context,
  required BoardController controller,
  required Offset globalPosition,
  required Offset worldPosition,
  required VoidCallback onPasteFromClipboard,
  required VoidCallback onInsertImage,
}) async {
  final hit = controller.hitTestTopItem(worldPosition);
  if (hit != null && !controller.selectedItemIds.contains(hit.id)) {
    controller.selectItemAt(worldPosition);
  }

  final dark = controller.document.darkCanvas;
  final ink = BoardTheme.chromeInk(dark);
  final bg = dark ? const Color(0xFF23252B) : Colors.white;
  final hasSel = controller.hasSelection;
  final hasItems = controller.selectedItemIds.isNotEmpty;
  final isGrouped = controller.selectedItemIds
      .any((id) => controller.itemById(id)?.groupId != null);

  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final position = RelativeRect.fromRect(
    Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    Offset.zero & overlay.size,
  );

  final action = await showMenu<String>(
    context: context,
    position: position,
    color: bg,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    items: [
      if (!hasSel) ...[
        _item('add_sticky', Icons.sticky_note_2_outlined, '此处新建便签', ink),
        _item('add_text', Icons.text_fields_rounded, '此处新建文本框', ink),
        _item('add_shape', Icons.rounded_corner_rounded, '此处插入矩形', ink),
        _item('add_image', Icons.image_outlined, '插入图片…', ink),
        const PopupMenuDivider(),
        _item('paste', Icons.content_paste_rounded, '粘贴', ink),
      ] else ...[
        if (controller.singleSelectedItem != null &&
            controller.singleSelectedItem is! ImageItem &&
            !controller.singleSelectedItem!.locked)
          _item('edit', Icons.edit_outlined, '编辑文字', ink),
        _item('copy', Icons.copy_rounded, '复制', ink),
        _item('duplicate', Icons.control_point_duplicate_rounded, '创建副本', ink),
        if (hasItems) ...[
          const PopupMenuDivider(),
          if (controller.selectedItemIds.length >= 2)
            _item('group', Icons.layers_rounded, '组合', ink),
          if (isGrouped)
            _item('ungroup', Icons.layers_clear_rounded, '取消组合', ink),
          _item('front', Icons.flip_to_front_rounded, '置于顶层', ink),
          _item('back', Icons.flip_to_back_rounded, '置于底层', ink),
          _item('lock', Icons.lock_outline_rounded, '锁定 / 解锁', ink),
        ],
        const PopupMenuDivider(),
        _item('delete', Icons.delete_outline_rounded, '删除', BoardTheme.dangerRed),
      ],
    ],
  );

  switch (action) {
    case 'add_sticky':
      controller.addStickyNote(worldPosition);
    case 'add_text':
      controller.addTextItem(worldPosition, centerAtPosition: true, startEditing: true);
    case 'add_shape':
      controller.addShape(ShapeKind.roundedRect, worldPosition);
    case 'add_image':
      onInsertImage();
    case 'paste':
      if (!controller.pasteInternal(atWorldOffset: const Offset(24, 24))) {
        onPasteFromClipboard();
      }
    case 'edit':
      final s = controller.singleSelectedItem;
      if (s != null) controller.beginEditingItem(s.id);
    case 'copy':
      controller.copySelection();
    case 'duplicate':
      controller.duplicateSelection();
    case 'group':
      controller.groupSelection();
    case 'ungroup':
      controller.ungroupSelection();
    case 'front':
      controller.bringSelectionToFront();
    case 'back':
      controller.sendSelectionToBack();
    case 'lock':
      controller.toggleLockSelection();
    case 'delete':
      controller.deleteSelection();
  }
}

PopupMenuItem<String> _item(
  String value,
  IconData icon,
  String label,
  Color color,
) {
  return PopupMenuItem<String>(
    value: value,
    height: 38,
    child: Row(
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontSize: 13.5, color: color)),
      ],
    ),
  );
}
