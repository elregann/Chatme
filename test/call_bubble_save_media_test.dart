import 'dart:io';

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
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

  late Directory tempDir;
  late Directory inboxDir;
  final myPubkey = bip340.getPublicKey(_key(1));
  final peer = bip340.getPublicKey(_key(2));

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('call_bubble_media_test');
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
    // Windows may still hold a Hive file handle for a moment after close.
    // A leftover temp folder is harmless; failing the suite is not.
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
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
    final secretStore = InMemoryIdentitySecretStore();
    AppSettings.instance.setIdentitySecretStoreForTest(secretStore);
    await secretStore.write(privkey: _key(1), mnemonic: '');
    await settings.put('my_pubkey', myPubkey);
    AppSettings.instance.myPrivkey = _key(1);
    AppSettings.instance.myPubkey = myPubkey;
    ChatManager.instance.resetAliasIndex();
  });

  Future<String> savedBubbleContent() async {
    final messages = await ChatManager.instance.getMessages(peer);
    return messages.single.plaintext;
  }

  test('a video call bubble persists the video media slot', () async {
    await ChatManager.instance.saveCallBubble(
      myPubkey: myPubkey,
      peerPubkey: peer,
      direction: 'missed',
      durationSeconds: 0,
      timestampMs: 1000,
      mediaType: CallMediaType.video,
    );

    expect(await savedBubbleContent(), '[CALL]:missed:video:duration:0');
  });

  test('the default bubble is byte-for-byte the old voice format', () async {
    await ChatManager.instance.saveCallBubble(
      myPubkey: myPubkey,
      peerPubkey: peer,
      direction: 'outgoing',
      durationSeconds: 42,
      timestampMs: 2000,
    );

    expect(await savedBubbleContent(), '[CALL]:outgoing:voice:duration:42');
  });
}
