import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_drafts.dart';
import 'package:chatme/services/chat_mute_store.dart';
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
    tempDir = await Directory.systemTemp.createTemp('chatme_mute_selection_test');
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
  });

  Future<void> seedContacts(WidgetTester tester) async {
    await tester.runAsync(() async {
      final box = Hive.box<Contact>('contacts');
      await box.put(
        'budi',
        Contact(
          pubkey: 'budi',
          name: 'Budi',
          lastMessage: 'hello',
          lastChatTime: 200,
        ),
      );
      await box.put(
        'sinta',
        Contact(
          pubkey: 'sinta',
          name: 'Sinta',
          lastMessage: 'halo kapten',
          lastChatTime: 100,
        ),
      );
    });
  }

  Widget app() => MaterialApp(home: ChatsScreen(relayManager: RelayManager()));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  IconData toolbarMuteIcon(WidgetTester tester) =>
      (tester.widget<IconButton>(find.byKey(const Key('chat-mute-action'))).icon
              as Icon)
          .icon!;

  testWidgets(
      'long press enters selection and opens mute dialog for all selected',
      (tester) async {
    await seedContacts(tester);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await settle(tester);

    expect(find.byKey(const Key('chat-mute-action')), findsNothing);

    await tester.longPress(find.text('Budi'));
    await settle(tester);

    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byKey(const Key('chat-mute-action')), findsOneWidget);
    expect(toolbarMuteIcon(tester), Icons.notifications_off);

    await tester.tap(find.text('Sinta'));
    await settle(tester);
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat-mute-action')));
    await settle(tester);
    expect(find.text('Mute message notifications'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('Mute message notifications'), findsNothing);
    expect(ChatMuteStore.isMuted('budi'), isFalse);
    expect(ChatMuteStore.isMuted('sinta'), isFalse);

    await tester.tap(find.byKey(const Key('chat-selection-back')));
    await settle(tester);
    expect(find.byKey(const Key('chat-mute-action')), findsNothing);
  });

  testWidgets('all selected muted shows the unmute icon', (tester) async {
    await seedContacts(tester);
    await tester.runAsync(() async {
      await ChatMuteStore.muteForever('budi');
      await ChatMuteStore.muteForever('sinta');
    });
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await settle(tester);
    expect(find.byIcon(Icons.notifications_off), findsNWidgets(2));

    await tester.longPress(find.text('Budi'));
    await settle(tester);
    expect(toolbarMuteIcon(tester), Icons.notifications_active);

    await tester.tap(find.byKey(const Key('chat-selection-back')));
    await settle(tester);

    expect(find.byKey(const Key('chat-mute-action')), findsNothing);
    expect(find.byIcon(Icons.notifications_off), findsNWidgets(2));
  });

  testWidgets('mixed selection keeps the mute icon', (tester) async {
    await seedContacts(tester);
    await tester.runAsync(() async {
      await ChatMuteStore.muteForever('budi');
    });
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await settle(tester);

    await tester.longPress(find.text('Budi'));
    await settle(tester);
    expect(toolbarMuteIcon(tester), Icons.notifications_active);

    await tester.tap(find.text('Sinta'));
    await settle(tester);
    expect(toolbarMuteIcon(tester), Icons.notifications_off);

    // Cancel must leave both mute states untouched.
    await tester.tap(find.byKey(const Key('chat-mute-action')));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);

    expect(ChatMuteStore.isMuted('budi'), isTrue);
    expect(ChatMuteStore.isMuted('sinta'), isFalse);
  });

  testWidgets('message search rows keep their old tap behaviour',
      (tester) async {
    await seedContacts(tester);
    await tester.runAsync(() async {
      final chatKey = ChatManager.instance.getChatKey('me', 'budi');
      await Hive.box<ChatMessage>('chat_msgs').put(
        '$chatKey${ChatManager.messageKeySeparator}m1',
        ChatMessage(
          id: 'm1',
          senderPubkey: 'budi',
          receiverPubkey: 'me',
          content: 'halo bro',
          plaintext: 'halo bro',
          timestamp: 150,
          chatKey: chatKey,
        ),
      );
    });
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app());
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'halo');
    await tester.pumpAndSettle();

    final chatScrollable = find.ancestor(
      of: find.text('MESSAGES'),
      matching: find.byType(Scrollable),
    );
    await tester.drag(chatScrollable, const Offset(0, -300));
    await tester.pumpAndSettle();

    final candidates = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'halo bro',
    ).evaluate().toList();
    // The chat preview may also show this text; the later match is the
    // MESSAGES result row.
    expect(candidates, isNotEmpty);
    expect(find.text('MESSAGES'), findsOneWidget);
    final messageFinder = find.byWidget(candidates.last.widget);
    expect(messageFinder, findsOneWidget);
    final rowFinder = find.ancestor(
      of: messageFinder,
      matching: find.byType(ListTile),
    );
    final row = tester.widget<ListTile>(rowFinder);

    // MESSAGES rows stay non-selectable and keep their jump-to-message tap.
    expect(row.onLongPress, isNull);
    expect(find.byKey(const Key('chat-mute-action')), findsNothing);

    row.onTap?.call();
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ChatDetailScreen), findsOneWidget);

    // Let the scroll-to-message highlight timer finish before the test ends.
    await tester.pump(const Duration(seconds: 2));
  });
}
