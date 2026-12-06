import 'dart:io';

import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_drafts.dart';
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
    tempDir = await Directory.systemTemp.createTemp('chatme_draft_test');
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
    // Drafts are intentionally not cleared here: a widget test stores its
    // draft from inside fake async, and awaiting that box from the next test
    // would wait forever. Each test uses its own peer key instead.
  });

  Widget room(String pubkey) => MaterialApp(
        home: ChatDetailScreen(
          contact: Contact(pubkey: pubkey, name: 'Peer'),
          relayManager: RelayManager(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  test('a draft is stored raw and removed once it is only whitespace',
      () async {
    ChatDrafts.write('peer_store', 'What are you doing?');
    expect(ChatDrafts.read('peer_store'), 'What are you doing?');
    expect(ChatDrafts.read('peer_missing'), isNull);

    ChatDrafts.write('peer_store', '   ');
    expect(ChatDrafts.read('peer_store'), isNull);
    expect(
      Hive.box<String>(ChatDrafts.boxName).containsKey('peer_store'),
      isFalse,
    );

    ChatDrafts.write('peer_store', 'keep me');
    ChatDrafts.clear('peer_store');
    expect(ChatDrafts.read('peer_store'), isNull);
    await Hive.box<String>(ChatDrafts.boxName).flush();
  });

  test('a silent removal still refreshes the list on the final save',
      () async {
    ChatDrafts.write('peer_stale', 'hello');
    await Future<void>.delayed(Duration.zero);
    final before = ChatDrafts.revision.value;

    // The debounce deletes the draft without telling the list, then the final
    // save runs with nothing left to delete: the list must still be notified.
    ChatDrafts.write('peer_stale', '', notify: false);
    ChatDrafts.write('peer_stale', '', notify: true);
    await Future<void>.delayed(Duration.zero);
    final after = ChatDrafts.revision.value;

    // Flush before asserting so a red run cannot leave a pending write behind.
    await Hive.box<String>(ChatDrafts.boxName).flush();
    expect(after, before + 1);
  });

  testWidgets('the chat list previews a saved draft', (tester) async {
    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        'peer_preview',
        Contact(
          pubkey: 'peer_preview',
          name: 'Peer',
          lastMessage: 'hi',
          lastChatTime: 100,
        ),
      );
      ChatDrafts.write('peer_preview', 'What are you doing?');
      await Hive.box<String>(ChatDrafts.boxName).flush();
    });

    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: ChatsScreen(relayManager: RelayManager())),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Draft: What are you doing?'), findsOneWidget);

    final preview =
        tester.widget<Text>(find.text('Draft: What are you doing?'));
    expect(preview.style?.fontStyle, isNull);
    expect(preview.style?.color, ChatmeColors.textSecondary);

    final spans = (preview.textSpan as TextSpan).children!.cast<TextSpan>();
    expect(spans.first.text, 'Draft:');
    expect(spans.first.style?.color, ChatmeColors.accentPrimary);
    expect(spans.first.style?.fontStyle, isNull);
    expect(spans.last.text, ' What are you doing?');
    expect(spans.last.style?.color, isNull);
    expect(spans.last.style?.fontStyle, isNull);
  });

  testWidgets(
      'leaving a room refreshes the draft preview without a locked-tree build',
      (tester) async {
    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        'peer_leave',
        Contact(
          pubkey: 'peer_leave',
          name: 'Peer Leave',
          lastMessage: 'hi',
          lastChatTime: 100,
        ),
      );
      ChatDrafts.write('peer_leave', 'old draft');
      await Hive.box<String>(ChatDrafts.boxName).flush();
    });

    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: ChatsScreen(relayManager: RelayManager())),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Draft: old draft'), findsOneWidget);

    await tester.tap(find.text('Peer Leave'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(ChatDetailScreen), findsOneWidget);

    // Clear the restored draft: the debounce removes it silently, so only the
    // final save on the way out can tell the list behind the room.
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 450));
    expect(ChatDrafts.read('peer_leave'), isNull);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_rounded));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.takeException(), isNull);
    expect(find.byType(ChatDetailScreen), findsNothing);
    expect(find.text('Draft: old draft'), findsNothing);
  });

  // Keep this test last: it lets the room save a draft from a fake-async
  // timer, and the pending Hive write would block any later test that awaits
  // the same box. Production code is unaffected; this is a test-harness limit.
  testWidgets('typing keeps a draft that is restored when the room reopens',
      (tester) async {
    await tester.pumpWidget(room('peer_restore'));
    await settle(tester);

    await tester.enterText(find.byType(TextField), 'What are you doing?');
    await tester.pump(const Duration(milliseconds: 450));
    expect(ChatDrafts.read('peer_restore'), 'What are you doing?');

    // Leave the room: disposing the composer must not lose the draft.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(ChatDrafts.read('peer_restore'), 'What are you doing?');

    // Reopen: the text and the caret at the end come back together.
    await tester.pumpWidget(room('peer_restore'));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, 'What are you doing?');
    expect(field.controller?.selection.baseOffset, 'What are you doing?'.length);
  });
}
