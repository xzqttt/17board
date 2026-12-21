import 'dart:math' as math;
import 'dart:ui' as ui;

enum GuideAxis { vertical, horizontal }

class AlignmentGuideLine {
  const AlignmentGuideLine({
    required this.axis,
    required this.position,
    required this.spanStart,
    required this.spanEnd,
    this.isSpacing = false,
    this.spacingValue,
  });

  final GuideAxis axis;
  final double position;
  final double spanStart;
  final double spanEnd;
  final bool isSpacing;
  final double? spacingValue;
}

class AlignmentSnapResult {
  const AlignmentSnapResult({
    required this.snappedDelta,
    required this.guides,
  });

  final ui.Offset snappedDelta;
  final List<AlignmentGuideLine> guides;
}

/// Computes smart alignment guides (left/center/right, top/center/bottom) and
/// equal-spacing snapping for moving canvas objects.
class AlignmentEngine {
  const AlignmentEngine._();

  static AlignmentSnapResult computeSnap({
    required ui.Rect movingRect,
    required Iterable<ui.Rect> candidateRects,
    required double threshold,
  }) {
    final candidates = candidateRects.toList(growable: false);
    if (candidates.isEmpty || threshold <= 0) {
      return const AlignmentSnapResult(
        snappedDelta: ui.Offset.zero,
        guides: [],
      );
    }

    final movingXs = [movingRect.left, movingRect.center.dx, movingRect.right];
    final movingYs = [movingRect.top, movingRect.center.dy, movingRect.bottom];

    double bestDx = 0.0;
    double bestDistX = threshold + 0.001;
    AlignmentGuideLine? bestGuideX;

    double bestDy = 0.0;
    double bestDistY = threshold + 0.001;
    AlignmentGuideLine? bestGuideY;

    for (final c in candidates) {
      final candXs = [c.left, c.center.dx, c.right];
      for (final mx in movingXs) {
        for (final cx in candXs) {
          final dist = (cx - mx).abs();
          if (dist < bestDistX) {
            bestDistX = dist;
            bestDx = cx - mx;
            final start = math.min(movingRect.top, c.top) - 12.0;
            final end = math.max(movingRect.bottom, c.bottom) + 12.0;
            bestGuideX = AlignmentGuideLine(
              axis: GuideAxis.vertical,
              position: cx,
              spanStart: start,
              spanEnd: end,
            );
          }
        }
      }

      final candYs = [c.top, c.center.dy, c.bottom];
      for (final my in movingYs) {
        for (final cy in candYs) {
          final dist = (cy - my).abs();
          if (dist < bestDistY) {
            bestDistY = dist;
            bestDy = cy - my;
            final start = math.min(movingRect.left, c.left) - 12.0;
            final end = math.max(movingRect.right, c.right) + 12.0;
            bestGuideY = AlignmentGuideLine(
              axis: GuideAxis.horizontal,
              position: cy,
              spanStart: start,
              spanEnd: end,
            );
          }
        }
      }
    }

    final guides = <AlignmentGuideLine>[];
    if (bestGuideX != null) guides.add(bestGuideX);
    if (bestGuideY != null) guides.add(bestGuideY);

    // Equal-spacing snap when at least 2 nearby peers exist on the same row/col.
    if (candidates.length >= 2) {
      final horiz = _checkEqualSpacing(
        movingRect,
        candidates,
        horizontal: true,
        threshold: threshold,
      );
      if (horiz != null && bestGuideX == null) {
        bestDx = horiz.$1;
        guides.add(horiz.$2);
      }
      final vert = _checkEqualSpacing(
        movingRect,
        candidates,
        horizontal: false,
        threshold: threshold,
      );
      if (vert != null && bestGuideY == null) {
        bestDy = vert.$1;
        guides.add(vert.$2);
      }
    }

    return AlignmentSnapResult(
      snappedDelta: ui.Offset(bestDx, bestDy),
      guides: guides,
    );
  }

  static (double, AlignmentGuideLine)? _checkEqualSpacing(
    ui.Rect moving,
    List<ui.Rect> candidates, {
    required bool horizontal,
    required double threshold,
  }) {
    final sorted = [...candidates];
    if (horizontal) {
      sorted.sort((a, b) => a.left.compareTo(b.left));
    } else {
      sorted.sort((a, b) => a.top.compareTo(b.top));
    }

    for (var i = 0; i < sorted.length - 1; i++) {
      final a = sorted[i];
      final b = sorted[i + 1];
      if (horizontal) {
        final overlapY = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
        if (overlapY < -40.0) continue;
        final gap = b.left - a.right;
        if (gap <= 4.0) continue;
        // Case 1: moving sits to the right of b.
        final targetLeft = b.right + gap;
        final dRight = targetLeft - moving.left;
        if (dRight.abs() <= threshold) {
          final midY = (moving.center.dy + b.center.dy) * 0.5;
          return (
            dRight,
            AlignmentGuideLine(
              axis: GuideAxis.horizontal,
              position: midY,
              spanStart: b.right,
              spanEnd: targetLeft,
              isSpacing: true,
              spacingValue: gap,
            ),
          );
        }
        // Case 2: moving sits to the left of a.
        final targetRight = a.left - gap;
        final dLeft = targetRight - moving.right;
        if (dLeft.abs() <= threshold) {
          final midY = (moving.center.dy + a.center.dy) * 0.5;
          return (
            dLeft,
            AlignmentGuideLine(
              axis: GuideAxis.horizontal,
              position: midY,
              spanStart: targetRight,
              spanEnd: a.left,
              isSpacing: true,
              spacingValue: gap,
            ),
          );
        }
        // Case 3: moving sits centered between a and b.
        final targetCenter = (a.right + b.left) * 0.5;
        final dMid = targetCenter - moving.center.dx;
        if (dMid.abs() <= threshold && moving.width < gap - 4.0) {
          final midY = (a.center.dy + b.center.dy) * 0.5;
          return (
            dMid,
            AlignmentGuideLine(
              axis: GuideAxis.horizontal,
              position: midY,
              spanStart: a.right,
              spanEnd: b.left,
              isSpacing: true,
              spacingValue: (gap - moving.width) * 0.5,
            ),
          );
        }
      } else {
        final overlapX = math.min(a.right, b.right) - math.max(a.left, b.left);
        if (overlapX < -40.0) continue;
        final gap = b.top - a.bottom;
        if (gap <= 4.0) continue;
        final targetTop = b.bottom + gap;
        final dBottom = targetTop - moving.top;
        if (dBottom.abs() <= threshold) {
          final midX = (moving.center.dx + b.center.dx) * 0.5;
          return (
            dBottom,
            AlignmentGuideLine(
              axis: GuideAxis.vertical,
              position: midX,
              spanStart: b.bottom,
              spanEnd: targetTop,
              isSpacing: true,
              spacingValue: gap,
            ),
          );
        }
        final targetBottom = a.top - gap;
        final dTop = targetBottom - moving.bottom;
        if (dTop.abs() <= threshold) {
          final midX = (moving.center.dx + a.center.dx) * 0.5;
          return (
            dTop,
            AlignmentGuideLine(
              axis: GuideAxis.vertical,
              position: midX,
              spanStart: targetBottom,
              spanEnd: a.top,
              isSpacing: true,
              spacingValue: gap,
            ),
          );
        }
      }
    }
    return null;
  }
}
