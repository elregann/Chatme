// call_third_party_missed_test.dart

import 'dart:io';

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/call_signal_push_id.dart';
import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/identity_secret_store.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelAll() async {}
}

String _key(int n) => n.toRadixString(16).padLeft(64, '0');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('remembered offers from a third person', () {
    test('a hangup after an ignored offer is recognised once', () {
      final tracker = ForeignOfferTracker();
      tracker.remember('c');
      expect(tracker.take('c'), isTrue);
      expect(tracker.take('c'), isFalse);
    });

    test('a hangup with no earlier offer is not recognised', () {
      final tracker = ForeignOfferTracker();
      expect(tracker.take('c'), isFalse);
    });

    test('an offer is only remembered for the sender who made it', () {
      final tracker = ForeignOfferTracker();
      tracker.remember('c');
      expect(tracker.take('d'), isFalse);
      expect(tracker.take('c'), isTrue);
    });

    test('an old offer is forgotten', () {
      var now = 1000;
      final tracker = ForeignOfferTracker(
        window: const Duration(minutes: 3),
        nowMs: () => now,
      );
      tracker.remember('c');
      now += const Duration(minutes: 4).inMilliseconds;
      expect(tracker.take('c'), isFalse);
    });

    test('an empty sender is never remembered', () {
      final tracker = ForeignOfferTracker();
      tracker.remember('');
      expect(tracker.take(''), isFalse);
    });
  });

  group('missed call from a third person during a call', () {
    late Directory tempDir;
    late Directory inboxDir;
    late InMemoryIdentitySecretStore secretStore;
    final myPubkey = bip340.getPublicKey(_key(1));
    final peerC = bip340.getPublicKey(_key(3));

    setUpAll(() async {
      FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
      tempDir =
          await Directory.systemTemp.createTemp('call_third_party_missed');
      inboxDir = Directory('${tempDir.path}${Platform.pathSeparator}inbox');
      await inboxDir.create();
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
    });

    tearDownAll(() async {
      BgInbox.baseDirectoryOverride = null;
      await Hive.close();
      await tempDir.delete(recursive: true);
    });

    setUp(() async {
      BgInbox.baseDirectoryOverride = inboxDir;
      SyncGate.resetForTest();
      await Hive.box('chats').clear();
      await Hive.box<ChatMessage>('chat_msgs').clear();
      await Hive.box<Contact>('contacts').clear();
      await Hive.box<CallLog>('call_logs').clear();
      final settings = Hive.box('settings');
      await settings.clear();
      secretStore = InMemoryIdentitySecretStore();
      AppSettings.instance.setIdentitySecretStoreForTest(secretStore);
      await secretStore.write(privkey: _key(1), mnemonic: '');
      await settings.put('my_pubkey', myPubkey);
      AppSettings.instance.myPrivkey = _key(1);
      AppSettings.instance.myPubkey = myPubkey;
      ChatManager.instance.resetAliasIndex();

      await CallManager.instance.stopCall();
      await Hive.box<CallLog>('call_logs').clear();
      await Hive.box<ChatMessage>('chat_msgs').clear();
    });

    List<ChatMessage> missedBubbles() => Hive.box<ChatMessage>('chat_msgs')
        .values
        .where((m) => m.plaintext.startsWith('[CALL]:missed:'))
        .toList();

    test('an ignored offer followed by a hangup leaves a missed call',
        () async {
      final manager = CallManager.instance;
      final pushId = CallSignalPushId.cancel('rumor_c1');

      await manager.noteThirdPartySignal(
        type: 'offer',
        sender: peerC,
        eventId: 'offer_c1',
        ignored: true,
      );
      await manager.noteThirdPartySignal(
        type: 'hangup',
        sender: peerC,
        eventId: 'rumor_c1',
        ignored: true,
      );

      expect(missedBubbles().map((m) => m.id), [pushId]);
      expect(missedBubbles().single.senderPubkey, peerC);
      final logs = Hive.box<CallLog>('call_logs');
      expect(logs.containsKey(pushId), isTrue);
      expect(logs.get(pushId)!.direction, 'missed');
    });

    test('an ignored video offer keeps the video icon in history', () async {
      final manager = CallManager.instance;
      final pushId = CallSignalPushId.cancel('rumor_c5');

      await manager.noteThirdPartySignal(
        type: 'offer',
        sender: peerC,
        eventId: 'offer_c5',
        ignored: true,
        mediaType: CallMediaType.video,
      );
      await manager.noteThirdPartySignal(
        type: 'hangup',
        sender: peerC,
        eventId: 'rumor_c5',
        ignored: true,
      );

      expect(missedBubbles().map((m) => m.id), [pushId]);
      expect(
        missedBubbles().single.plaintext,
        '[CALL]:missed:video:duration:0',
      );
      expect(
        Hive.box<CallLog>('call_logs').get(pushId)!.mediaType,
        CallMediaType.video.wireValue,
      );
    });

    test('the same hangup delivered twice leaves one missed call', () async {
      final manager = CallManager.instance;

      await manager.noteThirdPartySignal(
        type: 'offer',
        sender: peerC,
        eventId: 'offer_c2',
        ignored: true,
      );
      for (var i = 0; i < 2; i++) {
        await manager.noteThirdPartySignal(
          type: 'hangup',
          sender: peerC,
          eventId: 'rumor_c2',
          ignored: true,
        );
      }

      expect(missedBubbles(), hasLength(1));
      expect(Hive.box<CallLog>('call_logs').values, hasLength(1));
    });

    test('a hangup with no earlier ignored offer leaves nothing', () async {
      await CallManager.instance.noteThirdPartySignal(
        type: 'hangup',
        sender: peerC,
        eventId: 'rumor_c3',
        ignored: true,
      );

      expect(missedBubbles(), isEmpty);
      expect(Hive.box<CallLog>('call_logs').values, isEmpty);
    });

    test('an offer that was not ignored is left to the normal call flow',
        () async {
      final manager = CallManager.instance;

      await manager.noteThirdPartySignal(
        type: 'offer',
        sender: peerC,
        eventId: 'offer_c4',
        ignored: false,
      );
      await manager.noteThirdPartySignal(
        type: 'hangup',
        sender: peerC,
        eventId: 'rumor_c4',
        ignored: false,
      );

      expect(missedBubbles(), isEmpty);
    });
  });
}
