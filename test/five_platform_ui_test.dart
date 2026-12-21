import 'package:board17/engine/board_controller.dart';
import 'package:board17/engine/viewport_controller.dart';
import 'package:board17/models/board.dart';
import 'package:board17/models/board_item.dart';
import 'package:board17/models/device_role.dart';
import 'package:board17/models/stroke.dart';
import 'package:board17/ui/screens/whiteboard_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

BoardController _createController(String id) {
  final doc = BoardDocument(
    id: id,
    title: '五端测试',
    paperStyle: PaperStyle.dotGrid,
    darkCanvas: false,
    viewport: const BoardViewportData(),
    strokes: <Stroke>[],
    createdAtMs: 1,
    updatedAtMs: 1,
  );
  return BoardController(document: doc, viewport: ViewportController());
}

void main() {
  testWidgets('Phone defaults to view-first browse mode and toggles markup dock', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = _createController('phone-1');
    addTearDown(() {
      ctrl.viewport.dispose();
      ctrl.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: WhiteboardScreen(
          controller: ctrl,
          viewport: ctrl.viewport,
          deviceRoleOverride: DeviceRole.phone,
        ),
      ),
    );
    await tester.pump();

    expect(ctrl.activeTool, equals(CanvasTool.hand));
    expect(find.text('标注'), findsOneWidget);

    final g = await tester.startGesture(const Offset(200, 400), kind: PointerDeviceKind.touch);
    await g.moveTo(const Offset(140, 340));
    await g.up();
    await tester.pump();
    expect(ctrl.document.strokes, isEmpty);
    expect(ctrl.viewport.pan.dx, lessThan(0));

    await tester.tap(find.text('标注'));
    await tester.pump();
    expect(ctrl.activeTool, equals(CanvasTool.pen));
    expect(find.text('完成'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pump();
    expect(ctrl.activeTool, equals(CanvasTool.hand));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Tablet defaults to handwriting mode with Freeform top insert bar', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = _createController('tablet-1');
    addTearDown(() {
      ctrl.viewport.dispose();
      ctrl.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: WhiteboardScreen(
          controller: ctrl,
          viewport: ctrl.viewport,
          deviceRoleOverride: DeviceRole.tablet,
        ),
      ),
    );
    await tester.pump();

    expect(ctrl.activeTool, equals(CanvasTool.pen));
    await tester.tap(find.byTooltip('插入便签 (N)'));
    await tester.pump();
    expect(ctrl.document.items.length, equals(1));
    expect(ctrl.document.items.single, isA<StickyNoteItem>());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Desktop defaults to select mode, double-click edits inline text, and commits on Escape', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = _createController('desktop-1');
    addTearDown(() {
      ctrl.viewport.dispose();
      ctrl.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: WhiteboardScreen(
          controller: ctrl,
          viewport: ctrl.viewport,
          deviceRoleOverride: DeviceRole.desktop,
        ),
      ),
    );
    await tester.pump();

    expect(ctrl.activeTool, equals(CanvasTool.select));

    await tester.tapAt(const Offset(500, 380));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(500, 380));
    await tester.pump();
    await tester.pump();

    expect(ctrl.editingItemId, isNotNull);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), '桌面直输文字');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(ctrl.editingItemId, isNull);
    expect(ctrl.document.items.length, equals(1));
    final textItem = ctrl.document.items.single as TextItem;
    expect(textItem.text, equals('桌面直输文字'));
    await tester.pump(const Duration(seconds: 3));
  });
}
