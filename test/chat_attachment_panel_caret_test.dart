import 'dart:io';

import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/widgets/chat_media_attachment_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';
import 'package:remixicon/remixicon.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_attach_caret_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChatMessageAdapter());
    }
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<String>('profile_pictures');
    await Hive.openBox('processed_events');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() {
    ChatScreenRegistry.clear();
    AppSettings.instance.myPubkey = 'me';
  });

  Widget app() => MaterialApp(
        home: ChatDetailScreen(
          contact: Contact(pubkey: 'peer', name: 'Peer'),
          relayManager: RelayManager(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('opening the media panel keeps the caret without the keyboard',
      (tester) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(find.byKey(ChatMediaAttachmentPanel.panelKey), findsWidgets);
    expect(field.focusNode?.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets(
      'tapping the attachment icon again keeps the caret without the keyboard',
      (tester) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);
    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(find.byKey(ChatMediaAttachmentPanel.panelKey), findsNothing);
    expect(field.focusNode?.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('tapping the field with the media panel open brings the keyboard',
      (tester) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);
    await tester.tap(find.byType(TextField));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(find.byKey(ChatMediaAttachmentPanel.panelKey), findsNothing);
    expect(field.focusNode?.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });
}

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}
}
