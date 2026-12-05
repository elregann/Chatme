import 'package:chatme/widgets/chat_composer_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const listKey = ValueKey<String>('test-list');
  const composerKey = ValueKey<String>('test-composer');

  Widget app({
    required Widget Function(BuildContext, double inset) builder,
    double composerHeight = 64,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: ChatComposerLayout(
          builder: builder,
          composer: SizedBox(
            key: composerKey,
            height: composerHeight,
            width: double.infinity,
          ),
        ),
      ),
    );
  }

  Widget scrollableList() {
    return ListView.builder(
      key: listKey,
      itemCount: 40,
      itemExtent: 48,
      itemBuilder: (context, index) => Text('item $index'),
    );
  }

  testWidgets('the list fills the layout and the composer sits on the bottom edge',
      (tester) async {
    await tester.pumpWidget(app(builder: (context, inset) => scrollableList()));
    await tester.pump();

    final layout = tester.getRect(find.byType(ChatComposerLayout));
    final list = tester.getRect(find.byKey(listKey));
    final composer = tester.getRect(find.byKey(composerKey));

    expect(list, layout);
    expect(composer.bottom, closeTo(layout.bottom, 0.5));
    expect(composer.height, 64);
  });

  testWidgets('the builder receives the measured composer height',
      (tester) async {
    double? reported;
    await tester.pumpWidget(app(builder: (context, inset) {
      reported = inset;
      return scrollableList();
    }));
    await tester.pump();

    expect(reported, 64);
  });

  testWidgets('a taller composer updates the inset in the next frame',
      (tester) async {
    double? reported;

    await tester.pumpWidget(app(
      composerHeight: 64,
      builder: (context, inset) {
        reported = inset;
        return scrollableList();
      },
    ));
    await tester.pump();
    expect(reported, 64);

    await tester.pumpWidget(app(
      composerHeight: 96,
      builder: (context, inset) {
        reported = inset;
        return scrollableList();
      },
    ));
    await tester.pump();

    expect(reported, 96);
    expect(tester.getRect(find.byKey(composerKey)).height, 96);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scrolling the list does not move the composer', (tester) async {
    await tester.pumpWidget(app(builder: (context, inset) => scrollableList()));
    await tester.pump();

    final before = tester.getRect(find.byKey(composerKey));

    await tester.drag(find.byKey(listKey), const Offset(0, -240));
    await tester.pump();

    expect(tester.getRect(find.byKey(composerKey)), before);
  });

  testWidgets('the composer area does not leak taps to the content behind it',
      (tester) async {
    var backgroundTaps = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => backgroundTaps++,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
            ChatComposerLayout(
              builder: (context, inset) => const SizedBox.expand(),
              composer: const SizedBox(
                key: composerKey,
                height: 64,
                width: double.infinity,
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    await tester.tapAt(tester.getCenter(find.byKey(composerKey)));
    await tester.pump();

    expect(backgroundTaps, 0);
  });
}
