import 'package:chatme/widgets/profile_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) {
  return MaterialApp(home: Scaffold(body: child));
}

void main() {
  group('ProfileMenuTile', () {
    testWidgets('shows the title with a chevron when it can be opened',
        (tester) async {
      await tester.pumpWidget(host(
        ProfileMenuTile(icon: Icons.lock, title: 'Privacy', onTap: () {}),
      ));

      expect(find.text('Privacy'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    });

    testWidgets('shows the value on the right of the chevron', (tester) async {
      await tester.pumpWidget(host(
        ProfileMenuTile(
          icon: Icons.videocam,
          title: 'Video quality',
          value: 'Auto · 540p',
          onTap: () {},
        ),
      ));

      expect(find.text('Auto · 540p'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Auto · 540p')).dx,
        lessThan(tester.getTopLeft(find.byIcon(Icons.chevron_right_rounded)).dx),
      );
    });

    testWidgets('a row without an action has no chevron', (tester) async {
      await tester.pumpWidget(host(
        const ProfileMenuTile(
          icon: Icons.info_outline,
          title: 'Version',
          value: '3.3.2',
        ),
      ));

      expect(find.text('3.3.2'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    });

    testWidgets('tapping the row runs its action', (tester) async {
      var taps = 0;
      await tester.pumpWidget(host(
        ProfileMenuTile(
          icon: Icons.lock,
          title: 'Privacy',
          onTap: () => taps++,
        ),
      ));

      await tester.tap(find.text('Privacy'));

      expect(taps, 1);
    });

    testWidgets('a long value is cut instead of overflowing', (tester) async {
      await tester.pumpWidget(host(
        ProfileMenuTile(
          icon: Icons.alternate_email,
          title: 'Global ID',
          value: 'a_very_long_handle_name_that_keeps_going@chatme',
          onTap: () {},
        ),
      ));

      expect(tester.takeException(), isNull);
    });
  });

  group('ProfileMenuCard', () {
    testWidgets('puts one divider between each pair of rows', (tester) async {
      await tester.pumpWidget(host(
        const ProfileMenuCard(
          children: [
            ProfileMenuTile(icon: Icons.dns, title: 'Relays'),
            ProfileMenuTile(icon: Icons.cloud, title: 'File servers'),
            ProfileMenuTile(icon: Icons.videocam, title: 'Video quality'),
          ],
        ),
      ));

      expect(find.byType(Divider), findsNWidgets(2));
      expect(find.text('Relays'), findsOneWidget);
      expect(find.text('Video quality'), findsOneWidget);
    });

    testWidgets('a single row has no divider', (tester) async {
      await tester.pumpWidget(host(
        const ProfileMenuCard(
          children: [ProfileMenuTile(icon: Icons.dns, title: 'Relays')],
        ),
      ));

      expect(find.byType(Divider), findsNothing);
    });
  });
}
