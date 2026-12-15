import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/widgets/chatme_bottom_sheet_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: child),
    ),
  );
}

BoxDecoration _decorationOf(WidgetTester tester) {
  final container = tester.widget<Container>(
    find.descendant(
      of: find.byType(ChatmeSheetShell),
      matching: find.byType(Container),
    ).first,
  );
  return container.decoration as BoxDecoration;
}

void main() {
  group('ChatmeSheetShell', () {
    testWidgets('draws the standard sheet shape', (tester) async {
      await tester.pumpWidget(_host(
        const ChatmeSheetShell(child: SizedBox(height: 40)),
      ));

      final decoration = _decorationOf(tester);
      expect(decoration.color, ChatmeColors.surfaceBase);
      expect(
        decoration.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(24)),
      );
      final border = decoration.border as Border;
      expect(border.top.color, ChatmeColors.borderSubtle);
      expect(border.top.width, 0.5);
      expect(decoration.boxShadow, hasLength(1));
    });

    testWidgets('spans the full width of the screen', (tester) async {
      await tester.pumpWidget(_host(
        const ChatmeSheetShell(child: SizedBox(height: 40)),
      ));

      final screenWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(tester.getSize(find.byType(ChatmeSheetShell)).width, screenWidth);
    });

    testWidgets('uses the given height', (tester) async {
      await tester.pumpWidget(_host(
        const ChatmeSheetShell(height: 360, child: SizedBox()),
      ));

      expect(tester.getSize(find.byType(ChatmeSheetShell)).height, 360);
    });

    testWidgets('follows a short content under a maximum height',
        (tester) async {
      await tester.pumpWidget(_host(
        const ChatmeSheetShell(
          constraints: BoxConstraints(maxHeight: 500),
          child: SizedBox(height: 80),
        ),
      ));

      expect(tester.getSize(find.byType(ChatmeSheetShell)).height, 80 + 2 * 0.5);
    });

    testWidgets('stops at the maximum height for a tall content',
        (tester) async {
      await tester.pumpWidget(_host(
        const ChatmeSheetShell(
          constraints: BoxConstraints(maxHeight: 200),
          child: SizedBox(height: 900),
        ),
      ));

      expect(tester.getSize(find.byType(ChatmeSheetShell)).height, 200);
    });
  });

  group('ChatmeSheetHandle', () {
    testWidgets('is a small centered bar', (tester) async {
      await tester.pumpWidget(_host(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [ChatmeSheetHandle()],
        ),
      ));

      final bar = find.descendant(
        of: find.byType(ChatmeSheetHandle),
        matching: find.byType(DecoratedBox),
      );
      expect(tester.getSize(bar), const Size(38, 4));
      expect(
        tester.getSize(find.byType(ChatmeSheetHandle)).height,
        4 + 10 + 8,
      );
    });
  });

  group('ChatmeSheetCloseButton', () {
    testWidgets('is a 32 point round button with a close icon',
        (tester) async {
      await tester.pumpWidget(_host(ChatmeSheetCloseButton(onTap: () {})));

      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(
        tester.getSize(find.byType(ChatmeSheetCloseButton)),
        const Size(32, 32),
      );
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(ChatmeSheetCloseButton),
          matching: find.byType(Container),
        ),
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(decoration.color, ChatmeColors.surfaceRaised);
    });

    testWidgets('runs onTap when pressed', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(ChatmeSheetCloseButton(onTap: () => taps++)));

      await tester.tap(find.byIcon(Icons.close_rounded));

      expect(taps, 1);
    });
  });
}
