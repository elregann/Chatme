import 'dart:io';

import 'package:chatme/chat_notification_handler.dart';
import 'package:chatme/core/utils/background_chat_actions.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/core/utils/notification_entry.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePlugin implements FlutterLocalNotificationsPlugin {
  final List<int> shownIds = [];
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
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    cancelled.add(id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tempDir;
  late _FakePlugin plugin;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bg_chat_summary');
    BgInbox.baseDirectoryOverride = tempDir;
    plugin = _FakePlugin();
  });

  tearDown(() async {
    BgInbox.baseDirectoryOverride = null;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('background mark read refreshes the summary of the remaining chats',
      () async {
    await BgInbox.addToStack(
      'alice',
      'a1',
      const NotificationEntry(sender: 'Alice', message: 'Monday', timeMs: 10),
    );
    await BgInbox.addToStack(
      'bob',
      'b1',
      const NotificationEntry(sender: 'Bob', message: 'Tuesday', timeMs: 20),
    );
    await BgInbox.addToStack(
      'carol',
      'c1',
      const NotificationEntry(sender: 'Carol', message: 'Wednesday', timeMs: 30),
    );
    await ChatNotificationHandler.showSummaryIfNeeded(plugin);
    plugin.shownIds.clear();

    await BackgroundChatActions.forgetNotificationStack('alice', plugin: plugin);

    expect(await BgInbox.latestPerConversation(), hasLength(2));
    expect(plugin.shownIds, [ChatNotificationHandler.summaryNotificationId]);
  });

  test('background reply cancels the summary when only one chat remains',
      () async {
    await BgInbox.addToStack(
      'alice',
      'a1',
      const NotificationEntry(sender: 'Alice', message: 'Monday', timeMs: 10),
    );
    await BgInbox.addToStack(
      'bob',
      'b1',
      const NotificationEntry(sender: 'Bob', message: 'Tuesday', timeMs: 20),
    );
    await ChatNotificationHandler.showSummaryIfNeeded(plugin);
    plugin.shownIds.clear();
    plugin.cancelled.clear();

    await BackgroundChatActions.forgetNotificationStack('alice', plugin: plugin);

    expect(await BgInbox.latestPerConversation(), hasLength(1));
    expect(plugin.shownIds, isEmpty);
    expect(plugin.cancelled, contains(ChatNotificationHandler.summaryNotificationId));
  });
}
