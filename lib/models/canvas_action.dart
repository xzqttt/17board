import 'board_item.dart';
import 'stroke.dart';

class IndexedStroke {
  const IndexedStroke({required this.index, required this.stroke});

  final int index;
  final Stroke stroke;
}

class IndexedItem {
  const IndexedItem({required this.index, required this.item});

  final int index;
  final BoardItem item;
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
  ClearBoardAction(
    List<Stroke> previousStrokes, [
    List<BoardItem> previousItems = const [],
  ])  : previousStrokes = List<Stroke>.unmodifiable(previousStrokes),
        previousItems = List<BoardItem>.unmodifiable(previousItems);

  final List<Stroke> previousStrokes;
  final List<BoardItem> previousItems;
}

final class AddItemsAction extends CanvasAction {
  AddItemsAction(List<BoardItem> items)
      : items = List<BoardItem>.unmodifiable(items);

  final List<BoardItem> items;
}

final class RemoveItemsAction extends CanvasAction {
  RemoveItemsAction(List<IndexedItem> entries)
      : entries = List<IndexedItem>.unmodifiable(
          [...entries]..sort((a, b) => a.index.compareTo(b.index)),
        );

  final List<IndexedItem> entries;
}

final class UpdateItemsAction extends CanvasAction {
  UpdateItemsAction({
    required Map<String, BoardItem> before,
    required Map<String, BoardItem> after,
  })  : before = Map<String, BoardItem>.unmodifiable(before),
        after = Map<String, BoardItem>.unmodifiable(after);

  final Map<String, BoardItem> before;
  final Map<String, BoardItem> after;
}

final class BatchTransformAction extends CanvasAction {
  BatchTransformAction({
    required Map<String, Stroke> strokesBefore,
    required Map<String, Stroke> strokesAfter,
    required Map<String, BoardItem> itemsBefore,
    required Map<String, BoardItem> itemsAfter,
  })  : strokesBefore = Map<String, Stroke>.unmodifiable(strokesBefore),
        strokesAfter = Map<String, Stroke>.unmodifiable(strokesAfter),
        itemsBefore = Map<String, BoardItem>.unmodifiable(itemsBefore),
        itemsAfter = Map<String, BoardItem>.unmodifiable(itemsAfter);

  final Map<String, Stroke> strokesBefore;
  final Map<String, Stroke> strokesAfter;
  final Map<String, BoardItem> itemsBefore;
  final Map<String, BoardItem> itemsAfter;
}

final class CompositeAction extends CanvasAction {
  CompositeAction(List<CanvasAction> actions)
      : actions = List<CanvasAction>.unmodifiable(actions);

  final List<CanvasAction> actions;
}
