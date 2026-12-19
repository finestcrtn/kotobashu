import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/fixed_bottom_chat_layout.dart';

void main() {
  testWidgets('long chat content scrolls while bottom controls stay pinned', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FixedBottomChatLayout(
            scrollKey: const ValueKey('test-chat-scroll'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 12; i++)
                  SizedBox(
                    key: ValueKey('long-item-$i'),
                    height: 110,
                    child: Text('Long reply item $i'),
                  ),
              ],
            ),
            bottom: const SizedBox(
              key: ValueKey('pinned-controls'),
              height: 120,
              child: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      ),
    );

    final bottomBefore = tester.getRect(
      find.byKey(const ValueKey('pinned-controls')),
    );
    expect(bottomBefore.bottom, closeTo(800, 1));
    expect(
      tester.getSize(find.byKey(const ValueKey('long-item-0'))).height,
      110,
    );
    final viewport = tester.getRect(
      find.byKey(const ValueKey('test-chat-scroll')),
    );
    final lastBefore = tester.getRect(
      find.byKey(const ValueKey('long-item-11')),
    );
    expect(lastBefore.top, greaterThan(viewport.bottom));

    await tester.drag(
      find.byKey(const ValueKey('test-chat-scroll')),
      const Offset(0, -900),
    );
    await tester.pump();

    expect(
      tester.getRect(find.byKey(const ValueKey('long-item-11'))).top,
      lessThan(viewport.bottom),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('pinned-controls'))).bottom,
      closeTo(bottomBefore.bottom, 1),
    );
  });

  testWidgets(
    'short content centres in the real viewport and cannot scroll blank space',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FixedBottomChatLayout(
              scrollKey: const ValueKey('short-chat-scroll'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  SizedBox(
                    key: ValueKey('short-item'),
                    width: 100,
                    height: 100,
                  ),
                ],
              ),
              bottom: const SizedBox(height: 120),
            ),
          ),
        ),
      );

      // Viewport height = 800 - 120 = 680; the 100px item is centred at y=340.
      expect(
        tester.getCenter(find.byKey(const ValueKey('short-item'))).dy,
        closeTo(340, 1),
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(
        position.maxScrollExtent,
        0,
        reason: 'short content must not create a scrollable blank strip',
      );

      await tester.drag(
        find.byKey(const ValueKey('short-chat-scroll')),
        const Offset(0, 300),
      );
      await tester.pump();
      expect(
        tester.getCenter(find.byKey(const ValueKey('short-item'))).dy,
        closeTo(340, 1),
      );
    },
  );

  testWidgets('bottom controls resize above an onscreen keyboard inset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: true,
          body: FixedBottomChatLayout(
            content: const Center(child: Text('Conversation')),
            bottom: const SizedBox(
              key: ValueKey('pinned-controls'),
              height: 120,
              child: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      ),
    );

    final bottom = tester.getRect(
      find.byKey(const ValueKey('pinned-controls')),
    );
    expect(bottom.bottom, lessThanOrEqualTo(521));
    expect(bottom.top, greaterThan(350));
  });
}
