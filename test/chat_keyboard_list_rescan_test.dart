import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/services/keyboard_height.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_rescan_test');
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
    ChatManager.debugOnMessagesForChatSyncScan = null;
    AppSettings.instance.myPubkey = 'me';
    final chatKey = ChatManager.instance.getChatKey('me', 'peer');
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    // Pre-seed the remembered keyboard height so didChangeMetrics does not
    // start a Hive write inside the test's fake async zone.
    await Hive.box('settings').clear();
    await Hive.box('settings').put(
      KeyboardHeight.key(landscape: true),
      300.0,
    );
    await Hive.box('chats').put(chatKey, 30000);
    // A busy room: the scan below walks every key in the box on each call.
    for (var i = 1; i <= 200; i++) {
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

  tearDown(() {
    ChatManager.debugOnMessagesForChatSyncScan = null;
  });

  Widget app() => MaterialApp(
        home: ChatDetailScreen(
          contact: Contact(pubkey: 'peer', name: 'Peer'),
          relayManager: RelayManager(),
        ),
      );

  /// Pumps the room and lets its real mark-as-read I/O finish, so
  /// `_suppressChatRebuild` is not left on and hiding list rebuilds.
  Future<void> openRoom(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('the keyboard animation does not re-scan the message box per frame',
      (tester) async {
    await openRoom(tester);

    var scans = 0;
    ChatManager.debugOnMessagesForChatSyncScan = () => scans++;
    // Flush anything already pending, then measure only the keyboard slide.
    await tester.pumpAndSettle();
    scans = 0;

    addTearDown(tester.view.resetViewInsets);

    final ratio = tester.view.devicePixelRatio;
    // Slide the IME up in small steps, like the real keyboard. Two pumps per
    // step: one applies the new viewInsets, one runs the post-frame composer
    // measurement that rebuilds the message list.
    //
    // It ends exactly on the seeded 300 px. Otherwise the settle timer would
    // save a different height to Hive inside the fake async zone, and that
    // write never completes, leaving Hive.close() in tearDownAll stuck.
    for (var step = 1; step <= 10; step++) {
      tester.view.viewInsets = FakeViewPadding(bottom: step * 30.0 * ratio);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(
      scans,
      lessThanOrEqualTo(1),
      reason: 'Opening the keyboard re-scanned the whole message box $scans '
          'times. A room with thousands of messages pays that scan and sort '
          'on every IME frame because the list is rebuilt whenever the '
          'composer inset grows.',
    );
  });

  testWidgets('a message written to the box still refreshes the list',
      (tester) async {
    await openRoom(tester);

    var scans = 0;
    ChatManager.debugOnMessagesForChatSyncScan = () => scans++;
    await tester.pumpAndSettle();
    scans = 0;

    final chatKey = ChatManager.instance.getChatKey('me', 'peer');
    await tester.runAsync(() async {
      await Hive.box<ChatMessage>('chat_msgs').put(
        ChatManager.messageStorageKey(chatKey, 'm201'),
        ChatMessage(
          id: 'm201',
          senderPubkey: 'peer',
          receiverPubkey: 'me',
          content: '',
          plaintext: 'fresh message',
          timestamp: 201000,
          chatKey: chatKey,
        ),
      );
    });
    await tester.pump();
    await tester.pump();

    expect(scans, greaterThan(0),
        reason: 'A new message must invalidate the cached list.');
    expect(find.text('fresh message'), findsOneWidget);
  });
}

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}
}
