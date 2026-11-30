// missed_call_note_identity_test.dart

import 'dart:io';

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/call_signal_push_id.dart';
import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/main.dart' show shouldSkipMissedCallNote;
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}
}

String _key(int n) => n.toRadixString(16).padLeft(64, '0');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory inboxDir;
  final myPubkey = bip340.getPublicKey(_key(1));
  final peer = bip340.getPublicKey(_key(2));

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();

    tempDir = await Directory.systemTemp.createTemp('missed_call_note_identity');
    inboxDir = Directory('${tempDir.path}${Platform.pathSeparator}inbox');
    await inboxDir.create();
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CallLogAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<CallLog>('call_logs');
  });

  tearDownAll(() async {
    BgInbox.baseDirectoryOverride = null;
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    BgInbox.baseDirectoryOverride = inboxDir;
    SyncGate.resetForTest();
    await BgInbox.clearAll();
    await Hive.box('settings').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
  });

  ChatMessage missedBubble(String id, int timestamp) => ChatMessage(
        id: id,
        senderPubkey: peer,
        receiverPubkey: myPubkey,
        content: '[CALL]:missed:voice:duration:0',
        plaintext: '[CALL]:missed:voice:duration:0',
        timestamp: timestamp,
        status: 'read',
        chatKey: '$myPubkey-$peer',
      );

  test('a missed-call note keeps the shared cancel push id', () async {
    final eventId = CallSignalPushId.cancel('note_id');

    await BgInbox.recordMissedCall(peer, eventId: eventId);

    final notes = await BgInbox.takeMissedCalls();
    expect(notes, hasLength(1));
    expect(notes.single.peerPubkey, peer);
    expect(notes.single.eventId, eventId);
    expect(notes.single.timestampMs, greaterThan(0));
  });

  test('two notes from one peer both survive when their ids differ', () async {
    final firstId = CallSignalPushId.cancel('call_2');
    final secondId = CallSignalPushId.cancel('call_3');

    await BgInbox.recordMissedCall(peer, eventId: firstId);
    await BgInbox.recordMissedCall(peer, eventId: secondId);
    final notes = await BgInbox.takeMissedCalls();

    expect(notes.map((n) => n.eventId), containsAll([firstId, secondId]));
    expect(notes, hasLength(2));
  });

  test('a legacy note without an id is still read after an upgrade', () async {
    final dir = Directory('${inboxDir.path}${Platform.pathSeparator}bg_inbox');
    await File('${dir.path}${Platform.pathSeparator}m_${peer}_12345').create();

    final notes = await BgInbox.takeMissedCalls();
    expect(notes, hasLength(1));
    expect(notes.single.peerPubkey, peer);
    expect(notes.single.eventId, isEmpty);
    expect(notes.single.timestampMs, 12345);
  });

  test('a foreground cancel writes the same id a background note would use',
      () async {
    final eventId = CallSignalPushId.cancel('foreground_note');

    await ChatNotificationHandler.handleForegroundMessage(
      RemoteMessage(
        messageId: 'fcm_cancel_note',
        data: {
          'senderPubkey': peer,
          'senderName': 'Peer',
          'eventId': eventId,
          'type': 'call_cancel',
        },
      ),
      FlutterLocalNotificationsPlugin(),
    );

    final notes = await BgInbox.takeMissedCalls();
    expect(notes.single.eventId, eventId);
  });

  test('a relay bubble with the same id is not treated as a new missed call',
      () async {
    final eventId = CallSignalPushId.cancel('already_saved');
    final messages = [missedBubble(eventId, 999999)];

    expect(
      shouldSkipMissedCallNote(
        peerPubkey: peer,
        eventId: eventId,
        timestampMs: 111111,
        messages: messages,
      ),
      isTrue,
      reason: 'The push id is the identity, not the bubble timestamp.',
    );
  });

  test('a later call from the same peer keeps its own bubble', () async {
    final firstId = CallSignalPushId.cancel('call_1');
    final secondId = CallSignalPushId.cancel('call_2');
    final messages = [missedBubble(firstId, 1000)];

    expect(
      shouldSkipMissedCallNote(
        peerPubkey: peer,
        eventId: firstId,
        timestampMs: 1000,
        messages: messages,
      ),
      isTrue,
    );
    expect(
      shouldSkipMissedCallNote(
        peerPubkey: peer,
        eventId: secondId,
        timestampMs: 2000,
        messages: messages,
      ),
      isFalse,
      reason: 'Two calls under a minute apart must not overwrite each other.',
    );
  });

  test('a legacy note still uses its timestamp until it is drained', () async {
    final messages = [missedBubble('call_legacy', 1050)];

    expect(
      shouldSkipMissedCallNote(
        peerPubkey: peer,
        eventId: '',
        timestampMs: 1000,
        messages: messages,
      ),
      isTrue,
    );
  });
}
