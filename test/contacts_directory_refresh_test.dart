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
    tempDir = await Directory.systemTemp.createTemp('chatme_contacts_refresh');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('settings');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await Hive.box<Contact>('contacts').clear();
    final sidecar = File('${tempDir.path}${Platform.pathSeparator}contacts_sort_recent');
    if (sidecar.existsSync()) sidecar.deleteSync();
  });

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      final box = Hive.box<Contact>('contacts');
      final a = '1${'0' * 63}';
      final b = '2${'0' * 63}';
      final c = '3${'0' * 63}';
      await box.put(a, Contact(pubkey: a, name: 'alice', isSaved: true, savedAt: 100));
      await box.put(b, Contact(pubkey: b, name: 'bob', isSaved: true, savedAt: 300));
      await box.put(c, Contact(pubkey: c, name: 'carol', isSaved: true, savedAt: 200));
    });
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ContactsScreen(relayManager: _FakeRelay())),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('A-Z is the default and groups contacts by letter', (tester) async {
    await seed(tester);
    await open(tester);

    expect(find.text('MY CONTACTS'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-letter-A')), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-letter-B')), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-letter-C')), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets('Recent sorts by saved time and drops letter headers',
      (tester) async {
    await seed(tester);
    await open(tester);

    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();

    expect(find.text('A–Z'), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-letter-A')), findsNothing);

    final bob = tester.getTopLeft(find.text('bob')).dy;
    final carol = tester.getTopLeft(find.text('carol')).dy;
    final alice = tester.getTopLeft(find.text('alice')).dy;
    expect(bob < carol, isTrue);
    expect(carol < alice, isTrue);
  });

  testWidgets('sort choice survives reopening the page', (tester) async {
    await seed(tester);
    await open(tester);

    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await open(tester);

    expect(find.text('A–Z'), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-letter-A')), findsNothing);
  });
}
