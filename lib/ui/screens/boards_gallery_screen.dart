import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../engine/board_controller.dart';
import '../../models/board.dart';
import '../../models/board_item.dart';
import '../../models/stroke.dart';
import '../../storage/board_exporter.dart';
import '../../storage/board_repository.dart';
import '../canvas/canvas_painters.dart';
import '../theme/board_theme.dart';

class BoardsGalleryScreen extends StatefulWidget {
  const BoardsGalleryScreen({
    super.key,
    required this.repository,
    required this.currentBoardId,
    required this.onOpenBoard,
  });

  final BoardRepository repository;
  final String currentBoardId;
  final Future<void> Function(BoardDocument doc) onOpenBoard;

  @override
  State<BoardsGalleryScreen> createState() => _BoardsGalleryScreenState();
}

class _BoardsGalleryScreenState extends State<BoardsGalleryScreen> {
  List<BoardMeta> _boards = const [];
  final Map<String, ({List<Stroke> strokes, List<BoardItem> items})> _previews = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final list = await widget.repository.listBoards();
    if (!mounted) return;
    setState(() {
      _boards = list;
      _loading = false;
    });
    for (final meta in list) {
      unawaited(_loadPreview(meta.id));
    }
  }

  Future<void> _loadPreview(String id) async {
    final preview = await widget.repository.loadPreview(id);
    if (!mounted) return;
    setState(() {
      _previews[id] = preview;
    });
  }

  Future<void> _createBoard() async {
    final doc = await widget.repository.createBoard(title: '未命名白板');
    if (!mounted) return;
    await widget.onOpenBoard(doc);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _importBoard() async {
    try {
      final raw = await BoardExporter.pickBoardFileContent();
      if (raw == null) return;
      final parsed = BoardExporter.importBoardDocumentFromJson(raw);
      final saved = await widget.repository.importBoard(parsed);
      if (!mounted) return;
      await widget.onOpenBoard(saved);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入失败：$e')),
      );
    }
  }

  Future<void> _openMeta(BoardMeta meta) async {
    final doc = await widget.repository.loadBoard(meta.id);
    if (doc == null || !mounted) return;
    await widget.onOpenBoard(doc);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _renameMeta(BoardMeta meta) async {
    final textController = TextEditingController(text: meta.title);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名白板'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入白板名称'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(textController.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    textController.dispose();
    if (result == null || result.trim().isEmpty) return;
    await widget.repository.renameBoard(meta.id, result);
    await _refresh();
  }

  Future<void> _duplicateMeta(BoardMeta meta) async {
    await widget.repository.duplicateBoard(meta.id);
    await _refresh();
  }

  Future<void> _exportMeta(BoardMeta meta) async {
    final doc = await widget.repository.loadBoard(meta.id);
    if (doc == null) return;
    try {
      final path = await BoardExporter.exportAndShareBoard(doc);
      if (!mounted || path == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已导出 .17board 文件')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
  }

  Future<void> _deleteMeta(BoardMeta meta) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除白板'),
        content: Text('确定删除“${meta.title}”吗？此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: BoardTheme.dangerRed),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.repository.deleteBoard(meta.id);
    final remaining = await widget.repository.listBoards();
    if (remaining.isEmpty) {
      final fresh = await widget.repository.createBoard(title: '未命名白板');
      if (!mounted) return;
      await widget.onOpenBoard(fresh);
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (meta.id == widget.currentBoardId) {
      final next = await widget.repository.loadBoard(remaining.first.id);
      if (next != null) {
        await widget.onOpenBoard(next);
      }
    }
    await _refresh();
  }

  static String _formatTime(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final sameDay = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (sameDay) return '今天 $hh:$mm';
    return '${dt.month}/${dt.day} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width < 600 ? 2 : (width < 1000 ? 3 : 4);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F5F8),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF4F5F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          '17board',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: Color(0xFF1C1C1E),
          ),
        ),
        actions: [
          IconButton(
            tooltip: '导入 .17board',
            onPressed: _importBoard,
            icon: const Icon(Icons.file_open_outlined, color: Color(0xFF1C1C1E)),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _createBoard,
              style: FilledButton.styleFrom(
                backgroundColor: BoardTheme.accentBlue,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
                childAspectRatio: 1.05,
              ),
              itemCount: _boards.length,
              itemBuilder: (context, index) {
                final meta = _boards[index];
                final isCurrent = meta.id == widget.currentBoardId;
                final preview = _previews[meta.id] ?? (strokes: const <Stroke>[], items: const <BoardItem>[]);
                return _BoardCard(
                  meta: meta,
                  previewStrokes: preview.strokes,
                  previewItems: preview.items,
                  isCurrent: isCurrent,
                  updatedLabel: _formatTime(meta.updatedAtMs),
                  onTap: () => _openMeta(meta),
                  onRename: () => _renameMeta(meta),
                  onDuplicate: () => _duplicateMeta(meta),
                  onExport: () => _exportMeta(meta),
                  onDelete: () => _deleteMeta(meta),
                );
              },
            ),
    );
  }
}

class _BoardCard extends StatelessWidget {
  const _BoardCard({
    required this.meta,
    required this.previewStrokes,
    required this.previewItems,
    required this.isCurrent,
    required this.updatedLabel,
    required this.onTap,
    required this.onRename,
    required this.onDuplicate,
    required this.onExport,
    required this.onDelete,
  });

  final BoardMeta meta;
  final List<Stroke> previewStrokes;
  final List<BoardItem> previewItems;
  final bool isCurrent;
  final String updatedLabel;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isCurrent
                  ? BoardTheme.accentBlue
                  : const Color(0x16000000),
              width: isCurrent ? 1.8 : 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CustomPaint(
                  painter: BoardThumbnailPainter(
                    strokes: previewStrokes,
                    items: previewItems,
                    paperStyle: meta.paperStyle,
                    darkCanvas: meta.darkCanvas,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Color(0x12000000), width: 0.6),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            meta.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1C1C1E),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            meta.itemCount > 0
                                ? '$updatedLabel · ${meta.strokeCount} 笔 · ${meta.itemCount} 对象'
                                : '$updatedLabel · ${meta.strokeCount} 笔',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF8E8E93),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        size: 18,
                        color: Color(0xFF6E6E73),
                      ),
                      onSelected: (value) {
                        switch (value) {
                          case 'rename':
                            onRename();
                          case 'duplicate':
                            onDuplicate();
                          case 'export':
                            onExport();
                          case 'delete':
                            onDelete();
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(value: 'rename', child: Text('重命名')),
                        PopupMenuItem(value: 'duplicate', child: Text('复制')),
                        PopupMenuItem(value: 'export', child: Text('导出 .17board')),
                        PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            '删除',
                            style: TextStyle(color: BoardTheme.dangerRed),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Helper export hook kept lightweight for testability.
typedef GalleryBoardControllerFactory = BoardController Function(BoardDocument);
