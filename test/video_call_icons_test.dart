import 'dart:io';

import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/tab_calls.dart';
import 'package:chatme/tab_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelAll() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('video_call_icons_test');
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
    await Hive.close().timeout(
      const Duration(seconds: 2),
      onTimeout: () => <void>[],
    );
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    AppSettings.instance.myPubkey = 'me';
    await Hive.box('settings').clear();
    await Hive.box('settings').put('my_pubkey', 'me');
    await Hive.box<Contact>('contacts').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<CallLog>('call_logs').clear();
  });

  Future<void> settleList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('the chat list shows video icons for video calls', (tester) async {
    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        'video_peer',
        Contact(
          pubkey: 'video_peer',
          name: 'Video Peer',
          lastMessage: '[CALL]:incoming:video:duration:12',
          lastChatTime: 100,
        ),
      );
      await Hive.box<Contact>('contacts').put(
        'missed_video_peer',
        Contact(
          pubkey: 'missed_video_peer',
          name: 'Missed Video Peer',
          lastMessage: '[CALL]:missed:video:duration:0',
          lastChatTime: 99,
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(home: ChatsScreen(relayManager: RelayManager())),
    );
    await settleList(tester);

    expect(find.byIcon(Icons.videocam), findsOneWidget);
    expect(find.byIcon(Icons.videocam_off), findsOneWidget);
  });

  testWidgets('the call history shows video icons for video calls',
      (tester) async {
    await tester.runAsync(() async {
      await Hive.box<CallLog>('call_logs').put(
        'video_incoming',
        CallLog(
          id: 'video_incoming',
          peerPubkey: 'video_peer',
          peerName: 'Video Peer',
          direction: 'incoming',
          mediaType: 'video',
          timestamp: 1000,
          durationSeconds: 12,
        ),
      );
      await Hive.box<CallLog>('call_logs').put(
        'video_missed',
        CallLog(
          id: 'video_missed',
          peerPubkey: 'missed_video_peer',
          peerName: 'Missed Video Peer',
          direction: 'missed',
          mediaType: 'video',
          timestamp: 999,
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(home: CallsScreen(relayManager: RelayManager())),
    );
    await settleList(tester);

    expect(find.byIcon(Icons.videocam), findsOneWidget);
    expect(find.byIcon(Icons.videocam_off), findsOneWidget);
  });
}
