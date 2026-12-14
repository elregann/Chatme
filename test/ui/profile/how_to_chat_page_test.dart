import 'package:chatme/ui/profile/how_to_chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpPage(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: HowToChatPage()));
  }

  testWidgets('shows the intro and every topic collapsed', (tester) async {
    await pumpPage(tester);

    expect(find.text('How to chat'), findsOneWidget);
    expect(find.text(HowToChatContent.intro), findsOneWidget);
    expect(HowToChatContent.sections, isNotEmpty);

    for (final section in HowToChatContent.sections) {
      expect(find.text(section.title), findsOneWidget);
      for (final paragraph in section.paragraphs) {
        expect(find.text(paragraph), findsNothing);
      }
      for (final bullet in section.bullets) {
        expect(find.text(bullet), findsNothing);
      }
    }
  });

  testWidgets('tapping a topic reveals its text and keeps the rest closed',
      (tester) async {
    await pumpPage(tester);

    final first = HowToChatContent.sections.first;
    await tester.tap(find.byKey(HowToChatPage.sectionKey(first.title)));
    await tester.pumpAndSettle();

    for (final paragraph in first.paragraphs) {
      expect(find.text(paragraph), findsOneWidget);
    }
    for (final bullet in first.bullets) {
      expect(find.text(bullet), findsOneWidget);
    }

    final second = HowToChatContent.sections[1];
    for (final paragraph in second.paragraphs) {
      expect(find.text(paragraph), findsNothing);
    }
  });

  testWidgets('the back arrow leaves the page', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const HowToChatPage()),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('How to chat'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_rounded));
    await tester.pumpAndSettle();
    expect(find.text('How to chat'), findsNothing);
  });
}
