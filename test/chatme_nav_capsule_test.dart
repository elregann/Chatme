import 'package:chatme/core/theme/chatme_colors.dart';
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

  testWidgets('every item shows its icon with the label under it',
      (tester) async {
    await tester.pumpWidget(host());

    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Me'), findsOneWidget);
    expect(find.byKey(const ValueKey('chats-on')), findsOneWidget);
    expect(find.byKey(const ValueKey('contacts-off')), findsOneWidget);
    expect(find.byKey(const ValueKey('me-off')), findsOneWidget);

    final icon = tester.getRect(find.byKey(const ValueKey('contacts-off')));
    final label = tester.getRect(find.text('Contacts'));
    expect(label.top, greaterThanOrEqualTo(icon.bottom));
    expect(label.center.dx, closeTo(icon.center.dx, 0.5));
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

  testWidgets('the capsule has no border and keeps its size', (tester) async {
    await tester.pumpWidget(host());

    final capsule = find.byKey(const ValueKey('chatme-nav-capsule'));
    final decoration =
        tester.widget<Container>(capsule).decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceMenu);
    expect(decoration.border, isNull);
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

  testWidgets('labels are visible so there is no tooltip', (tester) async {
    await tester.pumpWidget(host());

    expect(find.byType(Tooltip), findsNothing);
  });

  testWidgets('the label is white, bold only on the selected item',
      (tester) async {
    await tester.pumpWidget(host(selected: 1));

    final selected = tester.widget<Text>(find.text('Contacts'));
    final other = tester.widget<Text>(find.text('Chats'));
    expect(selected.style!.color, Colors.white);
    expect(other.style!.color, Colors.white);
    expect(selected.style!.fontWeight, FontWeight.w700);
    expect(other.style!.fontWeight, FontWeight.w400);
    expect(selected.style!.fontSize, ChatmeNavCapsule.labelSize);
  });

  testWidgets('on a 360 wide phone four items give an 80 by 48 pill',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final four = [
      ...items,
      const ChatmeNavCapsuleItem(
        label: 'Discovery',
        icon: Icon(Icons.explore_outlined),
        selectedIcon: Icon(Icons.explore),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatmeNavCapsule(
              items: four,
              selectedIndex: 1,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );

    final capsule = tester.getSize(
      find.byKey(const ValueKey('chatme-nav-capsule')),
    );
    expect(capsule, const Size(328, 56));
    final pill = tester.getSize(
      find.byKey(const ValueKey('chatme-nav-indicator-1')),
    );
    expect(pill, const Size(80, 48));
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

      expect(bottom, 56 + 12 + 12 + 20);
      expect(lift, 56 + 12);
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
