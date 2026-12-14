// duplicate_sender_bubble_test.dart
//
// The self-wrap echo can come back before the local `temp_` row is
// reconciled with the Rumor ID, which used to store it under a second key.

import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const chatKey = 'chat_me_peer';

  ChatMessage msg(
    String id, {
    String sender = 'me',
    String receiver = 'peer',
    int timestamp = 1000,
    String status = 'sending',
    String plaintext = 'hello',
    String localId = '',
    String? replyToId,
  }) =>
      ChatMessage(
        id: id,
        localId: localId,
        senderPubkey: sender,
        receiverPubkey: receiver,
        content: '',
        plaintext: plaintext,
        timestamp: timestamp,
        status: status,
        chatKey: chatKey,
        replyToId: replyToId,
      );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_duplicate_sender');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    AppSettings.instance.myPubkey = 'me';
    ChatManager.debugOnMessagesForChatSyncScan = null;
    SyncGate.resetForTest();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('settings').clear();
  });

  group('sender-side duplicate bubble', () {
    test('an echo that arrives before the ID swap still leaves one bubble',
        () async {
      // The UI isolate stalled long enough for the self-wrap to come back
      // before updateMessageIdAndStatus() ran.
      final now = DateTime.now().millisecondsSinceEpoch;
      await ChatManager.instance.saveMessage(
        msg('temp_race', localId: 'temp_race', timestamp: now),
      );

      await ChatManager.instance.saveMessage(
        msg(
          'rumor_race',
          timestamp: (now ~/ 1000) * 1000, // Rumor timestamps are whole seconds.
          status: 'sent',
        ),
      );

      await ChatManager.instance.updateMessageIdAndStatus(
        'temp_race',
        'rumor_race',
        'sending',
        chatKey,
      );

      expect(ChatManager.instance.messagesForChatSync(chatKey), hasLength(1));
    });

    test('a send that throws after publishing still leaves one bubble',
        () async {
      // relay #1 accepted the event, relay #2's sink threw, so the composer
      // never called updateMessageIdAndStatus() and marked the row pending.
      final now = DateTime.now().millisecondsSinceEpoch;
      await ChatManager.instance.saveMessage(
        msg('temp_partial', localId: 'temp_partial', timestamp: now),
      );
      await ChatManager.instance.markMessagePending('temp_partial', chatKey);

      // The echo from relay #1 arrives first.
      await ChatManager.instance.saveMessage(
        msg(
          'rumor_partial',
          timestamp: (now ~/ 1000) * 1000,
          status: 'sent',
        ),
      );

      // The offline queue retries later and reconciles the row.
      await ChatManager.instance.updateMessageIdAndStatus(
        'temp_partial',
        'rumor_partial',
        'sending',
        chatKey,
      );

      final messages = ChatManager.instance.messagesForChatSync(chatKey);
      expect(messages, hasLength(1));
      // The bubble that was published is sent, not stuck pending.
      expect(messages.single.status, 'sent');
    });

    test('a queued send is adopted even when its echo is old', () async {
      // The offline queue re-sends with the message's original timestamp, so
      // the echo can be old while the temp row is still unreconciled.
      final old = DateTime.now().millisecondsSinceEpoch -
          const Duration(minutes: 10).inMilliseconds;
      await ChatManager.instance.saveMessage(
        msg('temp_queued', localId: 'temp_queued', timestamp: old),
      );
      await ChatManager.instance.markMessagePending('temp_queued', chatKey);

      await ChatManager.instance.saveMessage(
        msg(
          'rumor_queued',
          timestamp: (old ~/ 1000) * 1000,
          status: 'sent',
        ),
      );

      final messages = ChatManager.instance.messagesForChatSync(chatKey);
      expect(messages, hasLength(1));
      expect(messages.single.id, 'rumor_queued');
      expect(messages.single.localId, 'temp_queued');
    });

    test('restored own history does not scan the chat', () async {
      // A restore runs under SyncGate; its own messages are already sent.
      SyncGate.start('test');
      final old = DateTime.now().millisecondsSinceEpoch -
          const Duration(minutes: 10).inMilliseconds;
      var scans = 0;
      ChatManager.debugOnMessagesForChatSyncScan = () => scans++;

      await ChatManager.instance.saveMessage(
        msg('rumor_restored', timestamp: old, status: 'sent'),
      );
      ChatManager.debugOnMessagesForChatSyncScan = null;

      expect(scans, 0);
      expect(ChatManager.instance.messagesForChatSync(chatKey), hasLength(1));
    });

    test('a genuinely different self message is not adopted', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await ChatManager.instance.saveMessage(
        msg('temp_other', localId: 'temp_other', timestamp: now,
            plaintext: 'first'),
      );

      await ChatManager.instance.saveMessage(
        msg('rumor_other',
            timestamp: (now ~/ 1000) * 1000,
            status: 'sent',
            plaintext: 'second'),
      );

      expect(ChatManager.instance.messagesForChatSync(chatKey), hasLength(2));
    });
  });
}
