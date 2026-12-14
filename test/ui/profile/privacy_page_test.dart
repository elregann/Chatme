import 'dart:io';

import 'package:chatme/services/app_settings.dart';
import 'package:chatme/ui/profile/privacy_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_privacy_page');
    Hive.init(tempDir.path);
    await Hive.openBox('settings');
  });

  tearDownAll(() async {
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  setUp(() {
    AppSettings.instance.linkPreviewsEnabled = false;
    AppSettings.instance.readReceiptsEnabled = true;
    AppSettings.instance.saveToGalleryEnabled = false;
  });

  testWidgets('shows the three privacy switches with their current values',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivacyPage()));

    expect(find.text('Privacy'), findsOneWidget);
    expect(find.text('Link previews'), findsOneWidget);
    expect(find.text('Read receipts'), findsOneWidget);
    expect(find.text('Save to Gallery'), findsOneWidget);

    final values = tester
        .widgetList<SwitchListTile>(find.byType(SwitchListTile))
        .map((tile) => tile.value)
        .toList();
    expect(values, [false, true, false]);
  });

  testWidgets('a switch writes its setting', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivacyPage()));

    await tester.runAsync(() async {
      final tile = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Save to Gallery'),
      );
      tile.onChanged!(true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    expect(AppSettings.instance.saveToGalleryEnabled, isTrue);
    expect(Hive.box('settings').get('save_to_gallery'), isTrue);
  });

  testWidgets('the back arrow leaves the page', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const PrivacyPage()),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Link previews'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Link previews'), findsNothing);
  });
}
