import 'stroke.dart';

class IndexedStroke {
  const IndexedStroke({required this.index, required this.stroke});

  final int index;
  final Stroke stroke;
}

sealed class CanvasAction {
  const CanvasAction();
}

final class AddStrokeAction extends CanvasAction {
  const AddStrokeAction(this.stroke);

  final Stroke stroke;
}

final class RemoveStrokesAction extends CanvasAction {
  RemoveStrokesAction(List<IndexedStroke> entries)
      : entries = List<IndexedStroke>.unmodifiable(
          [...entries]..sort((a, b) => a.index.compareTo(b.index)),
        );

  final List<IndexedStroke> entries;
}

final class ReplaceStrokesAction extends CanvasAction {
  ReplaceStrokesAction({
    required List<IndexedStroke> before,
    required List<Stroke> after,
  })  : before = List<IndexedStroke>.unmodifiable(
          [...before]..sort((a, b) => a.index.compareTo(b.index)),
        ),
        after = List<Stroke>.unmodifiable(after);

  final List<IndexedStroke> before;
  final List<Stroke> after;
}

final class TransformStrokesAction extends CanvasAction {
  TransformStrokesAction({
    required Map<String, Stroke> before,
    required Map<String, Stroke> after,
  })  : before = Map<String, Stroke>.unmodifiable(before),
        after = Map<String, Stroke>.unmodifiable(after);

  final Map<String, Stroke> before;
  final Map<String, Stroke> after;
}

final class DuplicateStrokesAction extends CanvasAction {
  DuplicateStrokesAction(List<Stroke> added)
      : added = List<Stroke>.unmodifiable(added);

  final List<Stroke> added;
}

final class ClearBoardAction extends CanvasAction {
  ClearBoardAction(List<Stroke> previousStrokes)
      : previousStrokes = List<Stroke>.unmodifiable(previousStrokes);

  final List<Stroke> previousStrokes;
}
