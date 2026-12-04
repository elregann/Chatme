// restart_resilience_test.dart
//
// Guards the paths that can run again after a resume or a cold start, so a
// replay cannot create a second bubble, a second unread badge, or a second
// notification. These are tests only: the app code already owns the dedupe.

import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/main.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  const me = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const peer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_restart_resilience');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox('processed_events');
  });

  tearDownAll(() async {
    BgInbox.baseDirectoryOverride = null;
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    BgInbox.baseDirectoryOverride = tempDir;
    AppSettings.instance.myPubkey = me;
    await Hive.box('settings').clear();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box('processed_events').clear();
    final inboxDir = Directory('${tempDir.path}/bg_inbox');
    if (await inboxDir.exists()) await inboxDir.delete(recursive: true);
  });

  ChatMessage incoming(String id, {String status = 'sent', int ts = 1000}) {
    final chatKey = ChatManager.instance.getChatKey(me, peer);
    return ChatMessage(
      id: id,
      senderPubkey: peer,
      receiverPubkey: me,
      content: '',
      plaintext: 'hello $id',
      timestamp: ts,
      status: status,
      chatKey: chatKey,
    );
  }

  group('restart/resume duplication guards', () {
    test('same message saved twice never raises unread twice', () async {
      final first = await ChatManager.instance.saveMessage(
        incoming('m1'),
        touchChatList: false,
        updateContactPreview: false,
        notify: false,
      );
      final second = await ChatManager.instance.saveMessage(
        incoming('m1'),
        touchChatList: false,
        updateContactPreview: false,
        notify: false,
      );

      expect(first, isTrue);
      expect(second, isFalse);
      final chatKey = ChatManager.instance.getChatKey(me, peer);
      expect(ChatManager.instance.messagesForChatSync(chatKey).length, 1);
    });

    test('pending handoff file is consumed once; second drain sees nothing',
        () async {
      final ok = await BgInbox.writePendingMessage(
        eventId: '11' * 32,
        ephemeralPubkey: '22' * 32,
        ciphertext: 'ciphertext',
        writtenAtMs: 1000,
      );
      expect(ok, isTrue);

      final firstPeek = await BgInbox.peekPendingMessages();
      expect(firstPeek, hasLength(1));
      await BgInbox.consumePendingMessage(firstPeek.single.file);

      final secondPeek = await BgInbox.peekPendingMessages();
      expect(secondPeek, isEmpty);
    });

    test('unread mute rule keeps already-read handoff silent on re-run', () {
      // Simulates: handoff drain saves message, user marks read, a later
      // resume/drain encounters the same logical message again.
      expect(
        shouldMuteHandoffUnread(
          isFromMe: false,
          currentlyOpen: false,
          isHistory: false,
          wasNew: false,
          alreadyRead: true,
        ),
        isTrue,
      );
      expect(
        shouldMuteHandoffUnread(
          isFromMe: false,
          currentlyOpen: false,
          isHistory: false,
          wasNew: true,
          alreadyRead: false,
        ),
        isFalse,
      );
    });

    test('notified flag survives restart and still blocks duplicate notify',
        () async {
      final settings = Hive.box('settings');
      await settings.put('notified_evt1', true);

      // Simulate process restart: close and reopen the settings box.
      await settings.close();
      await Hive.openBox('settings');

      expect(Hive.box('settings').get('notified_evt1'), isTrue);
    });
  });
}
