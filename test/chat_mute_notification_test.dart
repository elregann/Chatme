import 'dart:io';

import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/services/chat_mute_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_mute_notif');
    BgInbox.baseDirectoryOverride = tempDir;
    Hive.init(tempDir.path);
    await Hive.openBox('settings');
    await Hive.openBox<int>(ChatMuteStore.boxName);
    ChatNotificationHandler.activeChatPubkey = null;
  });

  tearDown(() async {
    BgInbox.baseDirectoryOverride = null;
    if (Hive.isBoxOpen(ChatMuteStore.boxName)) {
      await Hive.box<int>(ChatMuteStore.boxName).close();
    }
    if (Hive.isBoxOpen('settings')) {
      await Hive.box('settings').close();
    }
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('a muted chat shows no message notification', () async {
    await ChatMuteStore.muteForever('muted_peer');

    await ChatNotificationHandler.showChatNotification(
      senderPubkey: 'muted_peer',
      senderName: 'Muted Peer',
      message: 'quiet please',
      messageId: 'msg1',
    );

    expect(await BgInbox.stackOf('muted_peer'), isEmpty);
  });

  test('mute check can use the authenticated peer pubkey', () async {
    await ChatMuteStore.muteForever('real_peer');

    await ChatNotificationHandler.showChatNotification(
      senderPubkey: 'payload_peer',
      senderName: 'Muted Peer',
      message: 'quiet please',
      messageId: 'msg2',
      mutePeerPubkey: 'real_peer',
    );

    expect(await BgInbox.stackOf('payload_peer'), isEmpty);
  });
}
