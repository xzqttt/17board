import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'engine/board_controller.dart';
import 'engine/viewport_controller.dart';
import 'models/board.dart';
import 'storage/board_repository.dart';
import 'storage/sync_coordinator.dart';
import 'ui/screens/whiteboard_screen.dart';
import 'ui/theme/board_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Board17App());
}

class Board17App extends StatefulWidget {
  const Board17App({
    super.key,
    this.repository,
    this.initialController,
    this.initialViewport,
  });

  final BoardRepository? repository;
  final BoardController? initialController;
  final ViewportController? initialViewport;

  @override
  State<Board17App> createState() => _Board17AppState();
}

class _Board17AppState extends State<Board17App> {
  late final BoardRepository _repo;
  SyncCoordinator? _syncCoordinator;
  ViewportController? _viewport;
  BoardController? _controller;
  bool _ownsResources = false;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? BoardRepository();
    if (widget.initialController != null && widget.initialViewport != null) {
      _controller = widget.initialController;
      _viewport = widget.initialViewport;
    } else {
      _ownsResources = true;
      unawaited(_bootstrap());
    }
  }

  Future<void> _bootstrap() async {
    final doc = await _repo.loadOrCreateInitialBoard();
    if (!mounted) return;
    final vp = ViewportController();
    final ctrl = BoardController(
      document: doc,
      viewport: vp,
      repository: _repo,
    );
    final sync = SyncCoordinator(
      repository: _repo,
      onRemoteBoardMerged: (BoardDocument merged) {
        _controller?.applyRemoteDocument(merged);
      },
      onRemoteBoardDeleted: (String deletedId) {
        unawaited(_handleRemoteBoardDeleted(deletedId));
      },
    );
    await sync.initialize();
    if (!mounted) {
      sync.dispose();
      ctrl.dispose();
      vp.dispose();
      return;
    }
    setState(() {
      _viewport = vp;
      _controller = ctrl;
      _syncCoordinator = sync;
    });
  }

  Future<void> _handleRemoteBoardDeleted(String deletedId) async {
    final ctrl = _controller;
    if (ctrl == null || ctrl.document.id != deletedId) return;
    final next = await _repo.loadOrCreateInitialBoard();
    if (!mounted || _controller == null) return;
    await _controller!.switchDocument(next);
  }

  @override
  void dispose() {
    if (_ownsResources) {
      _syncCoordinator?.dispose();
      _controller?.dispose();
      _viewport?.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '17board',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: BoardTheme.accentBlue,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: BoardTheme.lightCanvasBg,
      ),
      home: _controller != null && _viewport != null
          ? WhiteboardScreen(
              controller: _controller!,
              viewport: _viewport!,
              repository: _repo,
              syncCoordinator: _syncCoordinator,
            )
          : const Scaffold(
              backgroundColor: BoardTheme.lightCanvasBg,
              body: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
    );
  }
}
