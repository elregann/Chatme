// missed_call_notification_dedup_test.dart

import 'dart:io';

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/call_manager.dart';
import 'package:chatme/call_notification_handler.dart';
import 'package:chatme/chat_manager.dart';
import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/crypto/nip17.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/call_signal_push_id.dart';
import 'package:chatme/core/utils/notification_entry.dart';
import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/identity_secret_store.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _RecordingAndroidPlugin extends AndroidFlutterLocalNotificationsPlugin {
  final List<int> shown = [];
  final List<int> canceled = [];

  @override
  Future<void> show(
    int id,
    String? title,
    String? body, {
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async {
    shown.add(id);
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    canceled.add(id);
  }
}

String _key(int n) => n.toRadixString(16).padLeft(64, '0');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory inboxDir;
  late InMemoryIdentitySecretStore secretStore;
  late _RecordingAndroidPlugin platform;
  final myPubkey = bip340.getPublicKey(_key(1));
  final peer = bip340.getPublicKey(_key(2));

  setUpAll(() async {
    platform = _RecordingAndroidPlugin();
    FlutterLocalNotificationsPlatform.instance = platform;

    tempDir = await Directory.systemTemp.createTemp('missed_call_notification_dedup');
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
    ChatNotificationHandler.activeChatPubkey = null;

    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box<CallLog>('call_logs').clear();
    await Hive.box('settings').clear();
    await BgInbox.clearStack(peer);
    await BgInbox.takeMissedCalls();

    secretStore = InMemoryIdentitySecretStore();
    AppSettings.instance.setIdentitySecretStoreForTest(secretStore);
    await secretStore.write(privkey: _key(1), mnemonic: '');
    await Hive.box('settings').put('my_pubkey', myPubkey);
    AppSettings.instance.myPrivkey = _key(1);
    AppSettings.instance.myPubkey = myPubkey;
    ChatManager.instance.resetAliasIndex();

    await CallManager.instance.stopCall();
    CallManager.instance.pendingMissedCallId = null;
    await Hive.box<CallLog>('call_logs').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await BgInbox.clearStack(peer);
    await BgInbox.takeMissedCalls();
    platform.shown.clear();
    platform.canceled.clear();
  });

  Future<List<NotificationEntry>> waitForStack(int length) async {
    for (var i = 0; i < 50; i++) {
      final stack = await BgInbox.stackOf(peer);
      if (stack.length >= length) return stack;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return BgInbox.stackOf(peer);
  }

  Future<void> waitForShown(int count) async {
    for (var i = 0; i < 50 && platform.shown.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('call push ids come from the same relay rumor id the callee receives', () async {
    final alicePriv = _key(1);
    final alicePub = bip340.getPublicKey(alicePriv);
    final bobPriv = _key(2);
    final bobPub = bip340.getPublicKey(bobPriv);

    final wrapped = await Nip17.wrap(
      plaintext: '{"type":"hangup"}',
      senderPrivkey: alicePriv,
      senderPubkey: alicePub,
      receiverPubkey: bobPub,
      kind: Nip17.kindCallSignal,
      customTags: [
        ['p', bobPub],
      ],
    );
    final result = await Nip17.unwrap(
      giftWrapEvent: wrapped.giftWrap,
      receiverPrivkey: bobPriv,
      receiverPubkey: bobPub,
    );

    expect(result.rumorId, wrapped.rumorId);
    expect(CallSignalPushId.offer(wrapped.rumorId), 'call_${result.rumorId}');
    expect(CallSignalPushId.cancel(wrapped.rumorId), 'cancel_${result.rumorId}');
  });

  test('a background cancel flag stops local teardown adding a second Missed Call', () async {
    final pushId = CallSignalPushId.cancel('rumor_1');

    // Mirrors firebaseMessagingBackgroundHandler's call_cancel branch.
    await Hive.box('settings').put('notified_$pushId', true);
    await ChatNotificationHandler.showChatNotification(
      senderPubkey: peer,
      senderName: 'Peer',
      message: 'Missed Call',
      messageId: pushId,
      replyOnly: true,
      pluginInstance: FlutterLocalNotificationsPlugin(),
    );
    await waitForShown(1);
    expect((await waitForStack(1)).single.message, 'Missed Call');

    await ChatManager.instance.saveCallBubble(
      myPubkey: myPubkey,
      peerPubkey: peer,
      direction: 'missed',
      durationSeconds: 0,
      timestampMs: 111111,
      messageId: pushId,
    );
    await waitForShown(1);

    final stack = await waitForStack(1);
    expect(stack, hasLength(1));
    expect(stack.single.message, 'Missed Call');
    expect(platform.shown, hasLength(1));
    expect(Hive.box('settings').get('notified_$pushId'), isNull);
  });

  test('a local teardown claims the flag so a later call_cancel cannot re-alert',
      () async {
    final pushId = CallSignalPushId.cancel('rumor_2');

    await ChatManager.instance.saveCallBubble(
      myPubkey: myPubkey,
      peerPubkey: peer,
      direction: 'missed',
      durationSeconds: 0,
      timestampMs: 222222,
      messageId: pushId,
    );
    await waitForShown(1);

    expect(Hive.box('settings').get('notified_$pushId'), isTrue);
    expect((await waitForStack(1)).single.message, 'Missed Call');

    await ChatNotificationHandler.handleForegroundMessage(
      RemoteMessage(
        messageId: 'fcm_cancel_2',
        data: {
          'senderPubkey': peer,
          'senderName': 'Peer',
          'eventId': pushId,
          'type': 'call_cancel',
        },
      ),
      FlutterLocalNotificationsPlugin(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(platform.shown, hasLength(1));
    expect(
      platform.canceled,
      contains(CallNotificationHandler.incomingCallNotificationId),
    );
    expect(await BgInbox.stackOf(peer), hasLength(1));
    expect(await BgInbox.takeMissedCalls(), isEmpty);
  });

  test('a remote hangup hands its push id to the local missed-call bubble', () async {
    final manager = CallManager.instance;
    final pushId = CallSignalPushId.cancel('rumor_3');
    manager.currentCallDirection = CallType.incoming;
    manager.setSessionInfo('Peer', peer, Colors.blue);
    manager.pendingMissedCallId = pushId;

    await manager.stopCall(sendHangupSignal: false);
    await waitForShown(1);

    final bubbles = Hive.box<ChatMessage>('chat_msgs').values
        .where((m) => m.plaintext.startsWith('[CALL]:'))
        .toList();
    expect(bubbles, hasLength(1));
    expect(bubbles.single.id, pushId);
    expect(manager.pendingMissedCallId, isNull);
    expect(Hive.box('settings').get('notified_$pushId'), isTrue);
    expect((await waitForStack(1)).single.message, 'Missed Call');
  });

  test('an open room suppresses the alert but still claims the push id', () async {
    final pushId = CallSignalPushId.cancel('rumor_4');
    final binding = TestWidgetsFlutterBinding.instance;
    binding.resetInternalState();
    binding.platformDispatcher.initialLifecycleStateTestValue =
        'AppLifecycleState.resumed';
    binding.readTestInitialLifecycleStateFromNativeWindow();
    addTearDown(() {
      binding.resetInternalState();
      binding.platformDispatcher.initialLifecycleStateTestValue = '';
    });
    ChatNotificationHandler.activeChatPubkey = peer;

    await ChatManager.instance.saveCallBubble(
      myPubkey: myPubkey,
      peerPubkey: peer,
      direction: 'missed',
      durationSeconds: 0,
      timestampMs: 333333,
      messageId: pushId,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(platform.shown, isEmpty);
    expect(await BgInbox.stackOf(peer), isEmpty);
    expect(Hive.box('settings').get('notified_$pushId'), isTrue);

    await ChatNotificationHandler.handleForegroundMessage(
      RemoteMessage(
        messageId: 'fcm_cancel_4',
        data: {
          'senderPubkey': peer,
          'senderName': 'Peer',
          'eventId': pushId,
          'type': 'call_cancel',
        },
      ),
      FlutterLocalNotificationsPlugin(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(platform.shown, isEmpty);
    expect(await BgInbox.stackOf(peer), isEmpty);
  });
}
