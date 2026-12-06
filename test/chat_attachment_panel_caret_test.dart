import 'dart:io';

import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/services/keyboard_height.dart';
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
    // The remembered keyboard height matches the inset the tests simulate, so
    // the settle path never writes to Hive inside fake async.
    await Hive.box('settings').put(
      KeyboardHeight.key(landscape: true),
      300.0,
    );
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

  // The fake IME does not report metrics on its own, so drive the inset the way
  // a real keyboard would. 300 logical px is also the remembered height.
  void showKeyboard(WidgetTester tester) {
    tester.view.viewInsets = FakeViewPadding(
      bottom: 300 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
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
    // The panel leaves only once the keyboard has arrived and settled.
    showKeyboard(tester);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(find.byKey(ChatMediaAttachmentPanel.panelKey), findsNothing);
    expect(field.focusNode?.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
      'tapping the field does not drop focus and re-open the keyboard',
      (tester) async {
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    final node = field.focusNode!;
    var lostFocus = 0;
    void onFocusChange() {
      if (!node.hasFocus) lostFocus++;
    }

    node.addListener(onFocusChange);
    addTearDown(() => node.removeListener(onFocusChange));

    await tester.tap(find.byType(TextField));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(
      lostFocus,
      0,
      reason: 'The tap handler unfocused the field after TextField had already '
          'shown the keyboard. That hides the first keyboard and re-opens a '
          'second one.',
    );
    expect(node.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
      'tapping the field keeps the media panel up until the keyboard arrives',
      (tester) async {
    const dockKey = ValueKey<String>('chat-composer-dock');
    await tester.pumpWidget(app());
    await settle(tester);

    await tester.tap(find.byIcon(Remix.attachment_line));
    await settle(tester);

    final panel = find.byKey(ChatMediaAttachmentPanel.panelKey);
    expect(panel, findsWidgets);
    final dockBefore = tester.getRect(find.byKey(dockKey));

    await tester.tap(find.byType(TextField));
    // A single frame: the real IME has not reported its inset yet.
    await tester.pump();

    expect(
      panel,
      findsWidgets,
      reason: 'The media panel was unmounted before the keyboard arrived, so '
          'the dock collapses for a frame and the composer jumps down and up.',
    );
    final dockAfter = tester.getRect(find.byKey(dockKey));
    expect(dockAfter.height, closeTo(dockBefore.height, 1.0));

    // The keyboard arrives at the height the dock already reserved. The panel
    // can now leave without the composer moving a single pixel.
    showKeyboard(tester);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(panel, findsNothing);
    expect(tester.getRect(find.byKey(dockKey)).height,
        closeTo(dockBefore.height, 1.0));
  });
}

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}
}
