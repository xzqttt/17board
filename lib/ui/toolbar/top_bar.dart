import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/stroke.dart';
import '../../storage/sync_coordinator.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';
import 'sync_dialog.dart';

enum BoardMenuAction {
  paperDotGrid,
  paperGrid,
  paperRuled,
  paperBlank,
  toggleDarkCanvas,
  fitContent,
  exportPng,
  exportSvg,
  exportPdf,
  exportBoard,
  importBoard,
  clearBoard,
}

class TopFloatingBar extends StatelessWidget {
  const TopFloatingBar({
    super.key,
    required this.controller,
    required this.isCompact,
    required this.onBack,
    required this.onRename,
    required this.onMenuAction,
    this.centerWidget,
    this.syncCoordinator,
    this.onSyncTap,
  });

  final BoardController controller;
  final bool isCompact;
  final VoidCallback onBack;
  final VoidCallback onRename;
  final ValueChanged<BoardMenuAction> onMenuAction;
  final Widget? centerWidget;
  final SyncCoordinator? syncCoordinator;
  final VoidCallback? onSyncTap;

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final muted = BoardTheme.chromeMutedInk(dark);
    final accent = BoardTheme.accent(dark);

    return Row(
      children: [
        // Left pill: back + board title.
        Flexible(
          child: FrostedPill(
            dark: dark,
            borderRadius: 22,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '全部白板',
                  visualDensity: VisualDensity.compact,
                  onPressed: onBack,
                  icon: Icon(Icons.chevron_left_rounded, color: ink, size: 24),
                ),
                Flexible(
                  child: GestureDetector(
                    onTap: onRename,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        controller.document.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isCompact ? 14 : 15,
                          fontWeight: FontWeight.w600,
                          color: ink,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        if (centerWidget != null) ...[
          centerWidget!,
          const Spacer(),
        ],
        // Right pill: Undo / Redo / Stylus lock / More menu.
        FrostedPill(
          dark: dark,
          borderRadius: 22,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '撤销 (Cmd/Ctrl+Z)',
                visualDensity: VisualDensity.compact,
                onPressed: controller.canUndo ? controller.undo : null,
                icon: Icon(
                  Icons.undo_rounded,
                  size: 20,
                  color: controller.canUndo ? ink : muted.withValues(alpha: 0.4),
                ),
              ),
              IconButton(
                tooltip: '重做 (Cmd/Ctrl+Shift+Z)',
                visualDensity: VisualDensity.compact,
                onPressed: controller.canRedo ? controller.redo : null,
                icon: Icon(
                  Icons.redo_rounded,
                  size: 20,
                  color: controller.canRedo ? ink : muted.withValues(alpha: 0.4),
                ),
              ),
              const SizedBox(width: 2),
              Tooltip(
                message: controller.stylusOnlyMode
                    ? '手写笔防误触：开启（单指平移）'
                    : '手写笔防误触：关闭（手指可写）',
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: controller.toggleStylusOnlyMode,
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: controller.stylusOnlyMode
                          ? accent.withValues(alpha: 0.16)
                          : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      controller.stylusOnlyMode
                          ? Icons.draw_rounded
                          : Icons.touch_app_rounded,
                      size: 18,
                      color: controller.stylusOnlyMode ? accent : ink,
                    ),
                  ),
                ),
              ),
              if (syncCoordinator != null)
                CloudSyncStatusButton(
                  coordinator: syncCoordinator!,
                  dark: dark,
                  compact: isCompact,
                  onPressed: onSyncTap ??
                      () => showSyncDialog(context, syncCoordinator!),
                ),
              PopupMenuButton<BoardMenuAction>(
                tooltip: '更多操作',
                position: PopupMenuPosition.under,
                color: dark ? const Color(0xFF23252B) : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                onSelected: onMenuAction,
                icon: Icon(Icons.more_horiz_rounded, color: ink, size: 22),
                itemBuilder: (context) => [
                  _paperItem(
                    BoardMenuAction.paperDotGrid,
                    '点阵底纸',
                    controller.document.paperStyle == PaperStyle.dotGrid,
                    ink,
                    accent,
                  ),
                  _paperItem(
                    BoardMenuAction.paperGrid,
                    '方格底纸',
                    controller.document.paperStyle == PaperStyle.grid,
                    ink,
                    accent,
                  ),
                  _paperItem(
                    BoardMenuAction.paperRuled,
                    '横线底纸',
                    controller.document.paperStyle == PaperStyle.ruled,
                    ink,
                    accent,
                  ),
                  _paperItem(
                    BoardMenuAction.paperBlank,
                    '空白画布',
                    controller.document.paperStyle == PaperStyle.blank,
                    ink,
                    accent,
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: BoardMenuAction.toggleDarkCanvas,
                    child: _MenuRow(
                      icon: dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                      label: dark ? '切换浅色画布' : '切换深色画布',
                      color: ink,
                    ),
                  ),
                  PopupMenuItem(
                    value: BoardMenuAction.fitContent,
                    child: _MenuRow(
                      icon: Icons.fit_screen_rounded,
                      label: '适应全部内容',
                      color: ink,
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: BoardMenuAction.exportPng,
                    child: _MenuRow(
                      icon: Icons.image_outlined,
                      label: '导出 PNG 图片',
                      color: ink,
                    ),
                  ),
                  PopupMenuItem(
                    value: BoardMenuAction.exportSvg,
                    child: _MenuRow(
                      icon: Icons.polyline_outlined,
                      label: '导出矢量 SVG',
                      color: ink,
                    ),
                  ),
                  PopupMenuItem(
                    value: BoardMenuAction.exportPdf,
                    child: _MenuRow(
                      icon: Icons.picture_as_pdf_outlined,
                      label: '导出矢量 PDF',
                      color: ink,
                    ),
                  ),
                  PopupMenuItem(
                    value: BoardMenuAction.exportBoard,
                    child: _MenuRow(
                      icon: Icons.ios_share_rounded,
                      label: '导出 .17board 文件',
                      color: ink,
                    ),
                  ),
                  PopupMenuItem(
                    value: BoardMenuAction.importBoard,
                    child: _MenuRow(
                      icon: Icons.file_open_outlined,
                      label: '导入 .17board 文件',
                      color: ink,
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: BoardMenuAction.clearBoard,
                    child: _MenuRow(
                      icon: Icons.delete_sweep_outlined,
                      label: '清空画板',
                      color: BoardTheme.dangerRed,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  PopupMenuItem<BoardMenuAction> _paperItem(
    BoardMenuAction value,
    String label,
    bool selected,
    Color ink,
    Color accent,
  ) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(
            selected ? Icons.check_rounded : Icons.grid_4x4_rounded,
            size: 18,
            color: selected ? accent : ink.withValues(alpha: 0.4),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              color: ink,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(fontSize: 13.5, color: color),
        ),
      ],
    );
  }
}
