import 'package:material_ui/material_ui.dart';

import '../../engine/viewport_controller.dart';
import '../theme/board_theme.dart';
import 'frosted_pill.dart';

class ZoomPill extends StatelessWidget {
  const ZoomPill({
    super.key,
    required this.viewport,
    required this.dark,
    required this.showStepper,
    required this.onFitOrReset,
    required this.onZoomOut,
    required this.onZoomIn,
  });

  final ViewportController viewport;
  final bool dark;
  final bool showStepper;
  final VoidCallback onFitOrReset;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;

  @override
  Widget build(BuildContext context) {
    final ink = BoardTheme.chromeInk(dark);
    return ListenableBuilder(
      listenable: viewport,
      builder: (context, _) {
        final pct = (viewport.scale * 100).round();
        return FrostedPill(
          dark: dark,
          borderRadius: 18,
          padding: EdgeInsets.symmetric(
            horizontal: showStepper ? 4 : 10,
            vertical: 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showStepper)
                IconButton(
                  tooltip: '缩小',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: onZoomOut,
                  icon: Icon(Icons.remove_rounded, size: 16, color: ink),
                ),
              GestureDetector(
                onTap: onFitOrReset,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (showStepper)
                IconButton(
                  tooltip: '放大',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: onZoomIn,
                  icon: Icon(Icons.add_rounded, size: 16, color: ink),
                ),
            ],
          ),
        );
      },
    );
  }
}
