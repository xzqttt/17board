import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../theme/board_theme.dart';

/// Minimal frosted glass floating pill inspired by Apple Freeform.
class FrostedPill extends StatelessWidget {
  const FrostedPill({
    super.key,
    required this.dark,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    this.borderRadius = 26.0,
  });

  final bool dark;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x55000000) : const Color(0x16000000),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: BoardTheme.chromeSurface(dark),
              borderRadius: radius,
              border: Border.all(
                color: BoardTheme.chromeBorder(dark),
                width: 0.6,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Fades floating chrome out smoothly while the user is actively writing.
class AutoFadeChrome extends StatelessWidget {
  const AutoFadeChrome({
    super.key,
    required this.isDrawing,
    required this.child,
  });

  final ValueNotifier<bool> isDrawing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: isDrawing,
      builder: (context, drawing, inner) {
        return IgnorePointer(
          ignoring: drawing,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            opacity: drawing ? 0.28 : 1.0,
            child: inner,
          ),
        );
      },
      child: child,
    );
  }
}
