import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/widgets/chatme_glass_edge.dart';
import 'package:chatme/widgets/chatme_nav_capsule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final items = [
    const ChatmeNavCapsuleItem(
      label: 'Chats',
      icon: Badge(
        label: Text('3'),
        child: Icon(Icons.chat_bubble_outline, key: ValueKey('chats-off')),
      ),
      selectedIcon: Icon(Icons.chat_bubble, key: ValueKey('chats-on')),
    ),
    const ChatmeNavCapsuleItem(
      label: 'Contacts',
      icon: Icon(Icons.people_outline, key: ValueKey('contacts-off')),
      selectedIcon: Icon(Icons.people, key: ValueKey('contacts-on')),
    ),
    const ChatmeNavCapsuleItem(
      label: 'Me',
      icon: Icon(Icons.person_outline, key: ValueKey('me-off')),
      selectedIcon: Icon(Icons.person, key: ValueKey('me-on')),
    ),
  ];

  Widget host({int selected = 0, ValueChanged<int>? onSelected}) {
    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ChatmeNavCapsule(
                items: items,
                selectedIndex: selected,
                onSelected: onSelected ?? (_) {},
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('it shows icons only and no labels', (tester) async {
    await tester.pumpWidget(host());

    expect(find.text('Chats'), findsNothing);
    expect(find.text('Contacts'), findsNothing);
    expect(find.text('Me'), findsNothing);
    expect(find.byKey(const ValueKey('chats-on')), findsOneWidget);
    expect(find.byKey(const ValueKey('contacts-off')), findsOneWidget);
    expect(find.byKey(const ValueKey('me-off')), findsOneWidget);
  });

  testWidgets('the capsule has the fixed height and the menu color',
      (tester) async {
    await tester.pumpWidget(host());

    final capsule = find.byKey(const ValueKey('chatme-nav-capsule'));
    expect(tester.getSize(capsule).height, ChatmeNavCapsule.height);

    final box = tester.widget<Container>(capsule);
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceMenu);
  });

  testWidgets('the capsule has a thin Chatme border and keeps its size',
      (tester) async {
    await tester.pumpWidget(host());

    final capsule = find.byKey(const ValueKey('chatme-nav-capsule'));
    final decoration =
        tester.widget<Container>(capsule).decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceMenu);
    expect(
      decoration.border,
      Border.all(
        color: ChatmeColors.borderSubtle,
        width: ChatmeGlassEdge.hairlineWidth,
      ),
    );
    expect(tester.getSize(capsule).height, ChatmeNavCapsule.height);
  });

  testWidgets('it never grows wider than its maximum', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());

    final capsule = find.byKey(const ValueKey('chatme-nav-capsule'));
    expect(tester.getSize(capsule).width, ChatmeNavCapsule.maxWidth);
  });

  testWidgets('only the selected item has the indicator', (tester) async {
    await tester.pumpWidget(host(selected: 1));

    expect(find.byKey(const ValueKey('chatme-nav-indicator-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatme-nav-indicator-0')), findsNothing);
    expect(find.byKey(const ValueKey('chatme-nav-indicator-2')), findsNothing);
    expect(find.byKey(const ValueKey('contacts-on')), findsOneWidget);
  });

  testWidgets('tapping an item reports its index', (tester) async {
    int? tapped;
    await tester.pumpWidget(host(onSelected: (i) => tapped = i));

    await tester.tap(find.byKey(const ValueKey('chatme-nav-item-2')));

    expect(tapped, 2);
  });

  testWidgets('it uses no splash so taps do not draw sparkles', (tester) async {
    await tester.pumpWidget(host());

    final inkWell = tester.widget<InkWell>(
      find.byKey(const ValueKey('chatme-nav-item-0')),
    );
    expect(inkWell.splashFactory, NoSplash.splashFactory);
    expect(
      inkWell.overlayColor?.resolve(const <WidgetState>{}),
      Colors.transparent,
    );
  });

  testWidgets('a long press shows the label as a tooltip', (tester) async {
    await tester.pumpWidget(host());

    await tester.longPress(find.byKey(const ValueKey('chatme-nav-item-1')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Contacts'), findsOneWidget);
  });

  testWidgets('every item keeps its label for screen readers', (tester) async {
    await tester.pumpWidget(host(selected: 2));

    for (var i = 0; i < items.length; i++) {
      final semantics = tester.widget<Semantics>(
        find.byKey(ValueKey('chatme-nav-semantics-$i')),
      );
      expect(semantics.properties.label, items[i].label);
      expect(semantics.properties.button, isTrue);
      expect(semantics.properties.selected, i == 2);
    }
  });

  testWidgets('the unread badge of an item still shows', (tester) async {
    await tester.pumpWidget(host());

    expect(find.text('3'), findsNothing);
    await tester.pumpWidget(host(selected: 1));
    expect(find.text('3'), findsOneWidget);
  });

  group('ChatmeNavInset', () {
    testWidgets('reads zero without a capsule above it', (tester) async {
      late double bottom;
      late double lift;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            bottom = ChatmeNavInset.of(context);
            lift = ChatmeNavInset.fabLiftOf(context);
            return const SizedBox();
          },
        ),
      );

      expect(bottom, 0);
      expect(lift, 0);
    });

    testWidgets('gives tabs the reserved space', (tester) async {
      late double bottom;
      late double lift;
      await tester.pumpWidget(
        ChatmeNavInset(
          bottom: ChatmeNavCapsule.reserveFor(20),
          fabLift: ChatmeNavCapsule.footprint,
          child: Builder(
            builder: (context) {
              bottom = ChatmeNavInset.of(context);
              lift = ChatmeNavInset.fabLiftOf(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(bottom, 64 + 12 + 12 + 20);
      expect(lift, 64 + 12);
    });

    test('the reserve always clears the capsule and its gap', () {
      expect(
        ChatmeNavCapsule.reserveFor(0),
        greaterThan(ChatmeNavCapsule.height + ChatmeNavCapsule.bottomGap),
      );
      expect(
        ChatmeNavCapsule.reserveFor(30) - ChatmeNavCapsule.reserveFor(0),
        30,
      );
    });
  });
}
