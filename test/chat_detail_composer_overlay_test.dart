import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/keyboard_height.dart';
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/widgets/chatme_glass_edge.dart';
import 'package:chatme/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  const listKey = ValueKey<String>('chat-message-list');
  const composerKey = ValueKey<String>('chat-composer-dock');
  const scrollButtonKey = ValueKey<String>('chat-scroll-to-bottom');

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_composer_test');
    // Keep the background inbox on real files. Without this the room's
    // mark-as-read path waits on path_provider, which no test host answers,
    // leaving its rebuild suppression stuck on.
    BgInbox.baseDirectoryOverride = tempDir;
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChatMessageAdapter());
    }
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<String>('profile_pictures');
    await Hive.openBox('processed_events');
  });

  tearDownAll(() async {
    BgInbox.baseDirectoryOverride = null;
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    ChatScreenRegistry.clear();
    AppSettings.instance.myPubkey = 'me';
    final chatKey = ChatManager.instance.getChatKey('me', 'peer');
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    // Pre-seed the remembered keyboard height so didChangeMetrics does not
    // start a Hive write inside the test's fake async zone; a write that never
    // gets pumped leaves Hive.close() in tearDownAll waiting forever.
    await Hive.box('settings').clear();
    await Hive.box('settings').put(
      KeyboardHeight.key(landscape: true),
      300.0,
    );
    await Hive.box('chats').put(chatKey, 30000);
    for (var i = 1; i <= 30; i++) {
      await Hive.box<ChatMessage>('chat_msgs').put(
        ChatManager.messageStorageKey(chatKey, 'm$i'),
        ChatMessage(
          id: 'm$i',
          senderPubkey: 'me',
          receiverPubkey: 'peer',
          content: '',
          plaintext: 'message $i',
          timestamp: i * 1000,
          chatKey: chatKey,
        ),
      );
    }
  });

  Widget app() => MaterialApp(
        home: ChatDetailScreen(
          contact: Contact(pubkey: 'peer', name: 'Peer'),
          relayManager: RelayManager(),
        ),
      );

  /// Pumps the room and lets its real mark-as-read I/O finish. That I/O cannot
  /// progress inside the widget test's fake async zone, and while it is
  /// pending the room keeps returning its cached message list, which would
  /// hide state changes such as the scroll-to-bottom button.
  Future<void> openRoom(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    // The room's mark-as-read path walks real files. Inside a widget test it
    // advances only one I/O turn at a time, so alternate real async with
    // frames until that chain drains. Otherwise the room keeps its cached
    // message list and later state changes (scroll button) never render.
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('the list runs under the composer and the newest message stays above it',
      (tester) async {
    await openRoom(tester);

    final composer = tester.getRect(find.byKey(composerKey));
    final list = tester.getRect(find.byKey(listKey));
    final newestItem = find.byKey(
      const ValueKey<String>('chat-message-item-m30'),
    );
    final newest = tester.getRect(
      find.descendant(of: newestItem, matching: find.byType(MessageBubble)),
    );

    expect(list.bottom, closeTo(composer.bottom, 0.5));
    expect(composer.bottom, closeTo(600, 0.5));
    expect(composer.top - newest.bottom, inInclusiveRange(-0.5, 16));
  });

  testWidgets('scrolling the message list does not move the composer',
      (tester) async {
    await openRoom(tester);

    final before = tester.getRect(find.byKey(composerKey));

    await tester.drag(find.byKey(listKey), const Offset(0, -300));
    await tester.pump();

    expect(tester.getRect(find.byKey(composerKey)), before);
  });

  testWidgets('pulling past the newest message does not open a gap below it',
          (tester) async {
        await openRoom(tester);

        final newestBubble = find.descendant(
          of: find.byKey(const ValueKey<String>('chat-message-item-m30')),
          matching: find.byType(MessageBubble),
        );
        final before = tester.getRect(newestBubble);

        await tester.drag(find.byKey(listKey), const Offset(0, -150));
        await tester.pumpAndSettle();

        expect(tester.getRect(newestBubble), before);
      });

  testWidgets('a new message does not move the composer', (tester) async {
    await openRoom(tester);

    final before = tester.getRect(find.byKey(composerKey));

    // Write straight to the box the open room listens to. Going through
    // ChatManager.saveMessage would also run the notification/BgInbox path,
    // which needs real file and platform-channel I/O that a widget test's
    // fake async zone cannot drive. The box write is what the room reacts to.
    final chatKey = ChatManager.instance.getChatKey('me', 'peer');
    await tester.runAsync(() async {
      await Hive.box<ChatMessage>('chat_msgs').put(
        ChatManager.messageStorageKey(chatKey, 'm31'),
        ChatMessage(
          id: 'm31',
          senderPubkey: 'peer',
          receiverPubkey: 'me',
          content: '',
          plaintext: 'message 31',
          timestamp: 31000,
          chatKey: chatKey,
        ),
      );
    });
    await tester.pump();
    await tester.pump();

    expect(tester.getRect(find.byKey(composerKey)), before);
  });

  testWidgets('opening the keyboard raises the composer and keeps the newest message above it',
      (tester) async {
    await openRoom(tester);

    final dockBefore = tester.getRect(find.byKey(composerKey));

    // FakeViewPadding is in physical pixels; 300 logical px of keyboard.
    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    // One frame to apply the new metrics, one to measure the resized dock, and
    // one to lay the list out with the measured inset.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final composer = tester.getRect(find.byKey(composerKey));
    final newest = tester.getRect(find.descendant(
      of: find.byKey(const ValueKey<String>('chat-message-item-m30')),
      matching: find.byType(MessageBubble),
    ));

    // The dock itself stays pinned to the bottom and grows by the keyboard
    // height; the message list reserves that height, so the newest bubble
    // still sits one gap above the top of the dock.
    expect(composer.bottom, closeTo(600, 0.5));
    expect(composer.height - dockBefore.height, closeTo(300, 1));
    expect(composer.top - newest.bottom, inInclusiveRange(-0.5, 16));
  });

  testWidgets('the scroll-to-bottom button stays above the composer',
      (tester) async {
    await openRoom(tester);

    await tester.drag(find.byKey(listKey), const Offset(0, 500));
    await tester.pumpAndSettle();

    final button = find.byKey(scrollButtonKey);
    expect(button, findsOneWidget);
    expect(
      tester.getRect(button).bottom,
      lessThanOrEqualTo(tester.getRect(find.byKey(composerKey)).top),
    );
  });

  testWidgets('the empty state remains above the composer', (tester) async {
    // Hive writes started inside the fake async zone never finish.
    await tester.runAsync(() => Hive.box<ChatMessage>('chat_msgs').clear());

    await openRoom(tester);

    final composer = tester.getRect(find.byKey(composerKey));
    final emptyText = tester.getRect(find.text('No messages yet with Peer'));

    expect(emptyText.bottom, lessThan(composer.top));
  });

  LinearGradient scrimGradient(WidgetTester tester, ValueKey<String> key) {
    final box = tester.widget<DecoratedBox>(find.byKey(key));
    return (box.decoration as BoxDecoration).gradient! as LinearGradient;
  }

  testWidgets('a dark scrim sits behind the floating header and ignores taps',
      (tester) async {
    await openRoom(tester);

    const topScrimKey = ValueKey<String>('chat-top-scrim');
    final scrim = tester.getRect(find.byKey(topScrimKey));
    final list = tester.getRect(find.byKey(listKey));

    expect(scrim.top, 0);
    expect(scrim.width, list.width);
    expect(scrim.height, closeTo(2 + 54 + 8, 0.5));
    expect(
      find.ancestor(
        of: find.byKey(topScrimKey),
        matching: find.byType(IgnorePointer),
      ),
      findsWidgets,
    );

    final gradient = scrimGradient(tester, topScrimKey);
    expect(gradient.colors.first.a, closeTo(180 / 255, 0.01));
    expect(gradient.colors.last.a, 0);
  });

  testWidgets('a dark scrim covers the composer and the space under it',
      (tester) async {
    await openRoom(tester);

    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    const scrimKey = ValueKey<String>('chat-bottom-scrim');
    const fillKey = ValueKey<String>('chat-bottom-scrim-fill');
    final dock = tester.getRect(find.byKey(composerKey));
    final scrim = tester.getRect(find.byKey(scrimKey));
    final fill = tester.getRect(find.byKey(fillKey));

    expect(fill.bottom, closeTo(dock.bottom, 0.5));
    expect(fill.height, closeTo(300, 1));
    expect(scrim.bottom, closeTo(fill.top, 0.5));
    expect(scrim.top, lessThan(dock.top));
    expect(
      find.ancestor(
        of: find.byKey(scrimKey),
        matching: find.byType(IgnorePointer),
      ),
      findsWidgets,
    );

    final gradient = scrimGradient(tester, scrimKey);
    expect(gradient.colors.first.a, 0);
    expect(gradient.colors.last.a, closeTo(180 / 255, 0.01));
    expect(
      tester.widget<ColoredBox>(find.byKey(fillKey)).color.a,
      closeTo(180 / 255, 0.01),
    );
  });

  testWidgets('the header pieces and the input bar share the glass edge',
      (tester) async {
    await openRoom(tester);

    for (final key in const [
      'chat-header-back',
      'chat-header-profile',
      'chat-header-calls',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey<String>(key)),
          matching: find.byType(ChatmeGlassEdge),
        ),
        findsOneWidget,
        reason: key,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(composerKey),
        matching: find.byType(ChatmeGlassEdge),
      ),
      findsOneWidget,
    );
  });
}

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}
}
