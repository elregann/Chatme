import 'dart:io';

import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/notification_entry.dart';
import 'package:chatme/models/contact.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final List<int> shownIds = [];
  final List<NotificationDetails?> details = [];
  final List<int> cancelled = [];
  List<ActiveNotification> active = const [];

  @override
  Future<void> show(
    int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails, {
    String? payload,
  }) async {
    shownIds.add(id);
    details.add(notificationDetails);
    active = [...active.where((n) => n.id != id), ActiveNotification(id: id)];
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    cancelled.add(id);
    active = active.where((n) => n.id != id).toList();
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => active;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notif_reply');
    BgInbox.baseDirectoryOverride = tempDir;
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    await Hive.openBox('settings');
    final contacts = await Hive.openBox<Contact>('contacts');
    await contacts.put('alice', Contact(pubkey: 'alice', name: 'Alice'));
  });

  tearDown(() async {
    await Hive.close();
    BgInbox.baseDirectoryOverride = null;
    tempDir.deleteSync(recursive: true);
  });

  Future<void> seedAliceNotification(_FakePlugin plugin) async {
    await BgInbox.addToStack(
      'alice',
      'a1',
      const NotificationEntry(sender: 'Alice', message: 'halo el', timeMs: 10),
    );
    plugin.active = [
      ActiveNotification(id: ChatNotificationHandler.notificationId('alice')),
    ];
  }

  test('reply from notification keeps it and appends You message', () async {
    final plugin = _FakePlugin();
    await seedAliceNotification(plugin);

    await ChatNotificationHandler.appendReplyMessage(
      peerPubkey: 'alice',
      replyText: 'halo juga',
      plugin: plugin,
    );

    final notifId = ChatNotificationHandler.notificationId('alice');
    expect(plugin.cancelled, isNot(contains(notifId)));
    expect(plugin.shownIds, contains(notifId));

    final stack = await BgInbox.stackOf('alice');
    expect(stack, hasLength(2));
    expect(stack.last.sender, 'You');
    expect(stack.last.message, 'halo juga');

    final shown = plugin.details
        .where((d) => d?.android?.styleInformation is MessagingStyleInformation)
        .last!;
    final style = shown.android!.styleInformation! as MessagingStyleInformation;
    final messages = style.messages!;
    expect(messages.last.text, 'halo juga');
    expect(messages.last.person, isNull);
  });

  test('late reply does not bring back a notification that is gone', () async {
    final plugin = _FakePlugin();
    await seedAliceNotification(plugin);
    plugin.active = const [];

    await ChatNotificationHandler.appendReplyMessage(
      peerPubkey: 'alice',
      replyText: 'halo juga',
      plugin: plugin,
    );

    expect(plugin.shownIds, isEmpty);
    expect(await BgInbox.stackOf('alice'), hasLength(1));
  });

  test('late reply after the stack was cleared leaves nothing behind', () async {
    final plugin = _FakePlugin();
    await seedAliceNotification(plugin);
    await BgInbox.clearStack('alice');
    plugin.active = const [];

    await ChatNotificationHandler.appendReplyMessage(
      peerPubkey: 'alice',
      replyText: 'halo juga',
      plugin: plugin,
    );

    expect(plugin.shownIds, isEmpty);
    expect(await BgInbox.stackOf('alice'), isEmpty);
  });

  test('a message after the reply keeps the You line in order', () async {
    final plugin = _FakePlugin();
    await seedAliceNotification(plugin);

    await ChatNotificationHandler.appendReplyMessage(
      peerPubkey: 'alice',
      replyText: 'halo juga',
      plugin: plugin,
    );
    await BgInbox.addToStack(
      'alice',
      'a2',
      NotificationEntry(
        sender: 'Alice',
        message: 'lagi apa',
        timeMs: DateTime.now().millisecondsSinceEpoch + 5,
      ),
    );

    final stack = await BgInbox.stackOf('alice');
    expect(stack.map((e) => e.message), ['halo el', 'halo juga', 'lagi apa']);
    expect(stack[1].isMe, isTrue);
  });
}
