import 'dart:io';

import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/notification_entry.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/services/chat_mute_store.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final List<int> shownIds = [];
  final List<String?> payloads = [];
  final List<NotificationDetails?> details = [];
  final List<int> cancelled = [];

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails, {
    String? payload,
  }) async {
    shownIds.add(id);
    payloads.add(payload);
    details.add(notificationDetails);
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    cancelled.add(id);
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _FakePlugin plugin;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_notif_peer');
    BgInbox.baseDirectoryOverride = tempDir;
    Hive.init(tempDir.path);
    await Hive.openBox('settings');
    await Hive.openBox<int>(ChatMuteStore.boxName);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    final contacts = await Hive.openBox<Contact>('contacts');
    await contacts.put('real_peer', Contact(pubkey: 'real_peer', name: 'Real Peer'));
    ChatNotificationHandler.activeChatPubkey = null;
    plugin = _FakePlugin();
  });

  tearDown(() async {
    BgInbox.baseDirectoryOverride = null;
    if (Hive.isBoxOpen(ChatMuteStore.boxName)) {
      await Hive.box<int>(ChatMuteStore.boxName).close();
    }
    if (Hive.isBoxOpen('settings')) {
      await Hive.box('settings').close();
    }
    if (Hive.isBoxOpen('contacts')) {
      await Hive.box<Contact>('contacts').close();
    }
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('authenticated peer key is used for the stack, id and action payload',
      () async {
    await ChatNotificationHandler.showChatNotification(
      senderPubkey: 'payload_peer',
      senderName: 'Untrusted Name',
      message: 'hello',
      messageId: 'm1',
      mutePeerPubkey: 'real_peer',
      nameHint: 'Real Peer',
      pluginInstance: plugin,
    );

    expect(await BgInbox.stackOf('real_peer'), hasLength(1));
    expect(await BgInbox.stackOf('payload_peer'), isEmpty);
    expect(
      plugin.shownIds,
      contains(ChatNotificationHandler.notificationId('real_peer')),
    );
    // Mark as Read and Reply both receive the notification payload, so it
    // must name the conversation whose messages were actually unread.
    expect(plugin.payloads.first, 'real_peer');

    final style = plugin.details.first?.android?.styleInformation;
    expect(style, isA<MessagingStyleInformation>());
    final personKey = (style! as MessagingStyleInformation)
        .messages!
        .single
        .person!
        .key;
    expect(personKey, 'real_peer');
  });

  test('summary lists the authenticated conversation and clears with it',
      () async {
    await BgInbox.addToStack(
      'alice',
      'a1',
      const NotificationEntry(sender: 'Alice', message: 'from Monday', timeMs: 10),
    );

    await ChatNotificationHandler.showChatNotification(
      senderPubkey: 'payload_peer',
      senderName: 'Untrusted Name',
      message: 'from Tuesday',
      messageId: 'm2',
      mutePeerPubkey: 'real_peer',
      nameHint: 'Real Peer',
      pluginInstance: plugin,
    );

    final summary = plugin.details
        .where((d) => d?.android?.setAsGroupSummary == true)
        .last!;
    expect(
      (summary.android!.styleInformation! as InboxStyleInformation).lines,
      contains('Real Peer  from Tuesday'),
    );

    plugin.cancelled.clear();
    await ChatNotificationHandler.clearNotification('real_peer', plugin);

    expect(
      plugin.cancelled,
      contains(ChatNotificationHandler.summaryNotificationId),
    );
    expect(await BgInbox.latestPerConversation(), hasLength(1));
  });
}
