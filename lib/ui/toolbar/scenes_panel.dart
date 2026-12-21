import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/board.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';

/// Bottom-left frosted pill for Apple Freeform-style Scene navigation.
class ScenesNavPill extends StatelessWidget {
  const ScenesNavPill({
    super.key,
    required this.controller,
    required this.onOpenPanel,
    required this.onPrevScene,
    required this.onNextScene,
  });

  final BoardController controller;
  final VoidCallback onOpenPanel;
  final VoidCallback onPrevScene;
  final VoidCallback onNextScene;

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final accent = BoardTheme.accent(dark);
    final scenes = controller.scenes;
    final activeIdx = controller.activeSceneIndex;
    final hasScenes = scenes.isNotEmpty;
    final displayIdx = hasScenes ? activeIdx.clamp(0, scenes.length - 1) : -1;

    return FrostedPill(
      dark: dark,
      borderRadius: 18,
      padding: EdgeInsets.symmetric(
        horizontal: hasScenes ? 4 : 8,
        vertical: 2,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasScenes)
            IconButton(
              tooltip: '上一场景 (PageUp)',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              onPressed: onPrevScene,
              icon: Icon(Icons.chevron_left_rounded, size: 18, color: ink),
            ),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onOpenPanel,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.slideshow_rounded,
                    size: 16,
                    color: hasScenes ? accent : ink,
                  ),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 112),
                    child: Text(
                      hasScenes
                          ? '${displayIdx + 1}/${scenes.length} · ${scenes[displayIdx].title}'
                          : '场景',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (hasScenes)
            IconButton(
              tooltip: '下一场景 (PageDown)',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              onPressed: onNextScene,
              icon: Icon(Icons.chevron_right_rounded, size: 18, color: ink),
            ),
        ],
      ),
    );
  }
}

/// Floating scene list popover with capture, jump, rename, update, reorder, delete.
class ScenesDrawerPopover extends StatelessWidget {
  const ScenesDrawerPopover({
    super.key,
    required this.controller,
    required this.onCaptureScene,
    required this.onJumpToScene,
    required this.onRenameScene,
    required this.onUpdateScene,
    required this.onClose,
  });

  final BoardController controller;
  final VoidCallback onCaptureScene;
  final ValueChanged<int> onJumpToScene;
  final ValueChanged<BoardScene> onRenameScene;
  final ValueChanged<BoardScene> onUpdateScene;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final dark = controller.document.darkCanvas;
    final ink = BoardTheme.chromeInk(dark);
    final muted = BoardTheme.chromeMutedInk(dark);
    final accent = BoardTheme.accent(dark);
    final scenes = controller.scenes;
    final activeIdx = controller.activeSceneIndex;

    return FrostedPill(
      dark: dark,
      borderRadius: 20,
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 286,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  '场景导航',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: onClose,
                  icon: Icon(Icons.close_rounded, size: 18, color: muted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: onCaptureScene,
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('保存当前视口', style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(height: 8),
            if (scenes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  '尚未保存场景。把画布移到关键区域后点击「保存当前视口」，跨端可一键飞跃。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, height: 1.45, color: muted),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: scenes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, i) {
                    final sc = scenes[i];
                    final selected = i == activeIdx;
                    return Material(
                      color: selected
                          ? accent.withValues(alpha: 0.14)
                          : BoardTheme.chromeHover(dark),
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => onJumpToScene(i),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                          child: Row(
                            children: [
                              Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: selected ? accent : muted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  sc.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: ink,
                                  ),
                                ),
                              ),
                              PopupMenuButton<String>(
                                padding: EdgeInsets.zero,
                                iconSize: 18,
                                icon: Icon(Icons.more_vert_rounded, color: muted),
                                onSelected: (action) {
                                  switch (action) {
                                    case 'rename':
                                      onRenameScene(sc);
                                    case 'update':
                                      onUpdateScene(sc);
                                    case 'up':
                                      controller.reorderScene(i, i - 1);
                                    case 'down':
                                      controller.reorderScene(i, i + 1);
                                    case 'delete':
                                      controller.deleteScene(sc.id);
                                  }
                                },
                                itemBuilder: (context) => [
                                  const PopupMenuItem(value: 'rename', child: Text('重命名')),
                                  const PopupMenuItem(value: 'update', child: Text('更新为当前画面')),
                                  if (i > 0)
                                    const PopupMenuItem(value: 'up', child: Text('上移')),
                                  if (i < scenes.length - 1)
                                    const PopupMenuItem(value: 'down', child: Text('下移')),
                                  const PopupMenuDivider(),
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text('删除', style: TextStyle(color: BoardTheme.dangerRed)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
