import 'dart:io';

import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_drafts.dart';
import 'package:chatme/services/chat_mute_store.dart';
import 'package:chatme/services/chat_pin_store.dart';
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/tab_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';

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
    tempDir = await Directory.systemTemp.createTemp('chatme_pin_selection_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChatMessageAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CallLogAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<CallLog>('call_logs');
    await Hive.openBox<String>(ChatDrafts.boxName);
    await Hive.openBox<int>(ChatMuteStore.boxName);
    await Hive.openBox<int>(ChatPinStore.boxName);
    await Hive.openBox<String>('profile_pictures');
  });

  tearDownAll(() async {
    await Hive.close().timeout(
      const Duration(seconds: 2),
      onTimeout: () => <void>[],
    );
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    ChatScreenRegistry.clear();
    AppSettings.instance.myPubkey = 'me';
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<String>(ChatDrafts.boxName).clear();
    await Hive.box<int>(ChatMuteStore.boxName).clear();
    await Hive.box<int>(ChatPinStore.boxName).clear();
  });

  Contact chat(String key, String name, int time, {int unread = 0}) => Contact(
    pubkey: key,
    name: name,
    lastMessage: 'hello',
    lastChatTime: time,
    unreadCount: unread,
  );

  Future<void> seed(WidgetTester tester, List<Contact> contacts) async {
    await tester.runAsync(() async {
      final box = Hive.box<Contact>('contacts');
      for (final c in contacts) {
        await box.put(c.pubkey, c);
      }
    });
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: ChatsScreen(relayManager: RelayManager())),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  double rowTop(WidgetTester tester, String name) =>
      tester.getTopLeft(find.text(name)).dy;

  IconData toolbarPinIcon(WidgetTester tester) =>
      (tester.widget<IconButton>(find.byKey(const Key('chat-pin-action'))).icon
      as Icon)
          .icon!;

  testWidgets('the pin action shows only for a single selected chat',
          (tester) async {
        await seed(tester, [chat('budi', 'Budi', 200), chat('sinta', 'Sinta', 100)]);
        await openApp(tester);

        expect(find.byKey(const Key('chat-pin-action')), findsNothing);

        await tester.longPress(find.text('Budi'));
        await settle(tester);
        expect(find.byKey(const Key('chat-pin-action')), findsOneWidget);

        final pin = tester.getCenter(find.byKey(const Key('chat-pin-action')));
        final mute = tester.getCenter(find.byKey(const Key('chat-mute-action')));
        expect(pin.dx < mute.dx, isTrue);

        await tester.tap(find.text('Sinta'));
        await settle(tester);
        expect(find.text('2 selected'), findsOneWidget);
        expect(find.byKey(const Key('chat-pin-action')), findsNothing);
      });

  testWidgets('the toolbar icon is outlined to pin and filled to unpin',
          (tester) async {
        await seed(tester, [chat('budi', 'Budi', 200), chat('sinta', 'Sinta', 100)]);
        await tester.runAsync(() => ChatPinStore.pin('sinta'));
        await openApp(tester);

        await tester.longPress(find.text('Budi'));
        await settle(tester);
        expect(toolbarPinIcon(tester), Icons.push_pin_outlined);

        await tester.tap(find.byKey(const Key('chat-selection-back')));
        await settle(tester);

        await tester.longPress(find.text('Sinta'));
        await settle(tester);
        expect(toolbarPinIcon(tester), Icons.push_pin);
      });

  testWidgets('a pinned chat sits on top of newer chats', (tester) async {
    await seed(tester, [chat('budi', 'Budi', 200), chat('sinta', 'Sinta', 100)]);
    await openApp(tester);
    expect(rowTop(tester, 'Budi') < rowTop(tester, 'Sinta'), isTrue);
    expect(find.byIcon(Icons.push_pin), findsNothing);

    await tester.runAsync(() => ChatPinStore.pin('sinta'));
    await tester.pumpWidget(const SizedBox());
    await openApp(tester);

    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(rowTop(tester, 'Sinta') < rowTop(tester, 'Budi'), isTrue);
  });

  testWidgets('a newer chat with a badge never passes a pinned chat',
          (tester) async {
        await seed(tester, [
          chat('budi', 'Budi', 99999, unread: 42),
          chat('sinta', 'Sinta', 100),
        ]);
        await tester.runAsync(() => ChatPinStore.pin('sinta'));
        await openApp(tester);

        expect(find.text('42'), findsOneWidget);
        expect(rowTop(tester, 'Sinta') < rowTop(tester, 'Budi'), isTrue);
      });

  testWidgets('the newest pin is on top of older pins', (tester) async {
    await seed(tester, [
      chat('a', 'Anna', 300),
      chat('b', 'Beni', 200),
      chat('c', 'Cici', 100),
    ]);
    await tester.runAsync(() async {
      await ChatPinStore.pin('c', nowMs: 1);
      await ChatPinStore.pin('b', nowMs: 2);
    });
    await openApp(tester);

    expect(rowTop(tester, 'Beni') < rowTop(tester, 'Cici'), isTrue);
    expect(rowTop(tester, 'Cici') < rowTop(tester, 'Anna'), isTrue);
  });

  testWidgets('row icons run mute, pin, badge from left to right',
          (tester) async {
        await seed(tester, [chat('budi', 'Budi', 200, unread: 3)]);
        await tester.runAsync(() async {
          await ChatMuteStore.muteForever('budi');
          await ChatPinStore.pin('budi');
        });
        await openApp(tester);

        final mute = tester.getCenter(find.byIcon(Icons.notifications_off)).dx;
        final pin = tester.getCenter(find.byIcon(Icons.push_pin)).dx;
        final badge = tester.getCenter(find.text('3')).dx;
        expect(mute < pin, isTrue);
        expect(pin < badge, isTrue);
      });

  testWidgets('pin with a badge and pin alone both show the pin icon',
          (tester) async {
        await seed(tester, [
          chat('budi', 'Budi', 200, unread: 3),
          chat('sinta', 'Sinta', 100),
        ]);
        await tester.runAsync(() async {
          await ChatPinStore.pin('budi', nowMs: 1);
          await ChatPinStore.pin('sinta', nowMs: 2);
        });
        await openApp(tester);

        expect(find.byIcon(Icons.push_pin), findsNWidgets(2));
        expect(find.byIcon(Icons.notifications_off), findsNothing);
        expect(find.text('3'), findsOneWidget);
      });

  test('wiring: toasts, single selection, search, delete and startup', () {
    final source = File('lib/tab_chat.dart').readAsStringSync();
    expect(source.contains("ChatmeToast.show('Chat unpinned')"), isTrue);
    expect(source.contains("? 'Chat pinned'"), isTrue);
    expect(source.contains("'You can pin up to \${ChatPinStore.maxPins} chats'"),
        isTrue);
    expect(source.contains('if (_selectedPubkeys.length != 1) return;'), isTrue);
    expect(source.contains('pinsFirst: _searchQuery.isEmpty'), isTrue);
    expect(
      RegExp(r'ChatDrafts\.clear\(contact\.pubkey\);\s*await ChatPinStore\.unpin\(contact\.pubkey\);')
          .hasMatch(source),
      isTrue,
    );
    expect(
      File('lib/main.dart').readAsStringSync().contains("openBox<int>('chat_pins')"),
      isTrue,
    );
  });
}