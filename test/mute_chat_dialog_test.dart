import 'package:chatme/widgets/mute_chat_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mute dialog defaults to Always and returns selected choice', (tester) async {
    MuteDurationChoice? result;

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showMuteChatDialog(context);
          },
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Mute message notifications'), findsOneWidget);
    expect(
      find.text("They won't see that you muted this chat. You'll still get calls from them."),
      findsOneWidget,
    );
    expect(find.text('8 hours'), findsOneWidget);
    expect(find.text('1 week'), findsOneWidget);
    expect(find.text('Always'), findsOneWidget);

    // Default is Always when OK is pressed without changing.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(result, MuteDurationChoice.always);
  });

  testWidgets('mute dialog can pick 8 hours', (tester) async {
    MuteDurationChoice? result;

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showMuteChatDialog(context);
          },
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8 hours'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(result, MuteDurationChoice.eightHours);
  });

  testWidgets('mute dialog cancel returns null', (tester) async {
    MuteDurationChoice? result = MuteDurationChoice.always;

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showMuteChatDialog(context);
          },
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(result, isNull);
  });
}
