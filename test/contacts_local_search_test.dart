import 'dart:io';

import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/tab_contact.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';

class _FakeRelay extends RelayManager {
  @override
  void refreshProfileSubscription() {}
}

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelAll() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_contacts_local_search');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    await Hive.openBox<Contact>('contacts');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await Hive.box<Contact>('contacts').clear();
  });

  testWidgets('Contacts search says "Search contacts" without global results',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ContactsScreen(relayManager: _FakeRelay())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Search contacts'), findsOneWidget);
    expect(find.text('Search people'), findsNothing);
    expect(find.text('GLOBAL SEARCH'), findsNothing);
    expect(find.text('No users found on Chatme or Nostr'), findsNothing);
  });

  testWidgets('Contacts search only filters saved contacts', (tester) async {
    final alicePubkey = '1${'0' * 63}';
    final bobPubkey = '2${'0' * 63}';
    await tester.runAsync(() async {
      final box = Hive.box<Contact>('contacts');
      await box.put(
        alicePubkey,
        Contact(pubkey: alicePubkey, name: 'alice', isSaved: true),
      );
      await box.put(
        bobPubkey,
        Contact(pubkey: bobPubkey, name: 'bob', isSaved: true),
      );
    });

    await tester.pumpWidget(
      MaterialApp(home: ContactsScreen(relayManager: _FakeRelay())),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'ali');
    await tester.pump();
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('bob'), findsNothing);
    expect(find.text('GLOBAL SEARCH'), findsNothing);
    expect(find.text('MY CONTACTS'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('alice'), findsNothing);
    expect(find.text('bob'), findsNothing);
    expect(find.text('GLOBAL SEARCH'), findsNothing);
    expect(find.text('No users found on Chatme or Nostr'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);
  });

  testWidgets('no match shows a centered No results state', (tester) async {
    final alicePubkey = '1${'0' * 63}';
    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        alicePubkey,
        Contact(pubkey: alicePubkey, name: 'alice', isSaved: true),
      );
    });

    await tester.pumpWidget(
      MaterialApp(home: ContactsScreen(relayManager: _FakeRelay())),
    );
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No results'), findsOneWidget);
    expect(find.byIcon(Icons.search_off_rounded), findsOneWidget);
    expect(find.text('MY CONTACTS'), findsNothing);
    expect(find.text('No saved contacts yet'), findsNothing);
    expect(
      tester.getCenter(find.text('No results')).dx,
      closeTo(tester.getCenter(find.byType(Scaffold)).dx, 1),
    );

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsNothing);
    expect(find.text('alice'), findsOneWidget);
  });

  testWidgets('with no saved contacts the empty state wins until you search',
          (tester) async {
        await tester.pumpWidget(
          MaterialApp(home: ContactsScreen(relayManager: _FakeRelay())),
        );
        await tester.pumpAndSettle();
        expect(find.text('No saved contacts yet'), findsOneWidget);
        expect(find.text('No results'), findsNothing);

        await tester.enterText(find.byType(TextField), 'zzz');
        await tester.pump();
        expect(find.text('No results'), findsOneWidget);
        expect(find.text('No saved contacts yet'), findsNothing);
      });
}
