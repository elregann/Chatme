import 'dart:io';

import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/core/theme/chatme_card.dart';
import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_drafts.dart';
import 'package:chatme/services/chat_mute_store.dart';
import 'package:chatme/services/chat_pin_store.dart';
import 'package:chatme/ui/contacts/contact_profile.dart';
import 'package:chatme/widgets/chatme_nav_capsule.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:hive/hive.dart';
import 'package:remixicon/remixicon.dart';

class _SilentNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelAll() async {}
}

class _FakeCallScreen extends StatelessWidget {
  const _FakeCallScreen();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('CALL ROUTE')));
}

/// Records pushed routes. Fullscreen call routes are swapped for a lightweight
/// stand-in so CallScreen does not start WebRTC/platform channels in a widget
/// test; CallManager's session state is asserted instead.
class _ActionRecorderNavigator extends Navigator {
  final List<Route<dynamic>> pushedRoutes;

  const _ActionRecorderNavigator({
    required super.onGenerateRoute,
    required this.pushedRoutes,
  });

  @override
  _ActionRecorderNavigatorState createState() =>
      _ActionRecorderNavigatorState();
}

class _ActionRecorderNavigatorState extends NavigatorState {
  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    (widget as _ActionRecorderNavigator).pushedRoutes.add(route);
    if (route is PageRoute<T> && route.fullscreenDialog) {
      return super.push(MaterialPageRoute<T>(
        fullscreenDialog: true,
        builder: (_) => const _FakeCallScreen(),
      ));
    }
    return super.push(route);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  final relayManager = RelayManager();

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_profile_actions');
    BgInbox.baseDirectoryOverride = tempDir;
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChatMessageAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CallLogAdapter());
    await Hive.openBox('settings');
    await Hive.box('settings').put('my_pubkey', 'me');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<CallLog>('call_logs');
    await Hive.openBox('profile_meta');
    await Hive.openBox('profile_pictures');
    await Hive.openBox('processed_events');
    await Hive.openBox<String>(ChatDrafts.boxName);
    await Hive.openBox<int>(ChatMuteStore.boxName);
    await Hive.openBox<int>(ChatPinStore.boxName);
  });

  tearDownAll(() async {
    BgInbox.baseDirectoryOverride = null;
    await Hive.close()
        .timeout(const Duration(seconds: 2), onTimeout: () => <void>[]);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> seedContact() async {
    await Hive.box<Contact>('contacts').put(
      'peer',
      Contact(
        pubkey: 'peer',
        name: 'Alice',
        isSaved: true,
        lastMessage: 'hello',
        lastChatTime: 10,
      ),
    );
    await Hive.box('chats').put('peer', 10);
    await Hive.box('profile_meta').put(
      'peer',
      {'ts': 1, 'id': 'e1', 'about': 'bio line'},
    );
  }

  setUp(() async {
    AppSettings.instance.myPubkey = 'me';
    CallManager.instance.clearIdleSession();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box('profile_meta').clear();
    await Hive.box<int>(ChatMuteStore.boxName).clear();
    await Hive.box<int>(ChatPinStore.boxName).clear();
    await Hive.box<String>(ChatDrafts.boxName).clear();
    await seedContact();
  });

  Future<void> drainRoomIo(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.runAsync(() async {
      await Hive.box<ChatMessage>('chat_msgs').flush();
      await Hive.box<Contact>('contacts').flush();
      await Hive.box('chats').flush();
      await Hive.box('settings').flush();
    });
    await tester.pump();
  }

  Future<List<Route<dynamic>>> pumpProfile(
    WidgetTester tester, {
    Size size = const Size(800, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pushedRoutes = <Route<dynamic>>[];
    await tester.pumpWidget(MaterialApp(
      home: _ActionRecorderNavigator(
        pushedRoutes: pushedRoutes,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => ContactProfilePage(
            contact: Hive.box<Contact>('contacts').get('peer')!,
            relayManager: relayManager,
          ),
        ),
      ),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return pushedRoutes;
  }

  Future<void> flushMuteWrite(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.runAsync(
      () => Hive.box<int>(ChatMuteStore.boxName).flush(),
    );
    await tester.pump();
  }

  Finder actionButton(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration is BoxDecoration,
        ),
      );

  Container actionContainer(WidgetTester tester, String label) =>
      tester.widget<Container>(actionButton(label).first);

  void expectActionBorder(Container container) {
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceMenu);
    expect(decoration.borderRadius, BorderRadius.circular(ChatmeCard.radius));
    expect(
      decoration.border,
      Border.all(color: ChatmeColors.borderSubtle, width: 0.5),
    );
  }

  testWidgets('four separate bordered action buttons sit below bio and above username/QR',
      (tester) async {
    await pumpProfile(tester);

    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);

    for (final label in ['Message', 'Mute', 'Call', 'Video']) {
      expectActionBorder(actionContainer(tester, label));
      // Compact metrics match the floating navigation capsule.
      expect(
        tester.getSize(actionButton(label).first).height,
        ChatmeNavCapsule.height,
      );
      final text = tester.widget<Text>(find.text(label));
      expect(text.style?.fontSize, ChatmeNavCapsule.labelSize);
      expect(text.style?.height, 1.2);
      expect(text.textScaler, TextScaler.noScaling);
      final gap = tester.widget<SizedBox>(
        find.descendant(
          of: actionButton(label).first,
          matching: find.byType(SizedBox),
        ).last,
      );
      expect(gap.height, ChatmeNavCapsule.labelGap);
    }
    expect(
      tester.widget<Icon>(find.byIcon(Remix.chat_3_line)).size,
      ChatmeNavCapsule.iconSize,
    );
    expect(
      tester.getRect(actionButton('Mute').first).left -
          tester.getRect(actionButton('Message').first).right,
      6,
    );
    // Separate boxes, not one shared card: four distinct container elements.
    final boxes = {
      for (final label in ['Message', 'Mute', 'Call', 'Video'])
        actionButton(label).first.evaluate().single,
    };
    expect(boxes.length, 4);

    // Same border recipe as the nprofile / npub boxes.
    expectActionBorder(actionContainer(tester, 'nprofile'));

    // Exact icons used on the Chats page / room header.
    expect(find.byIcon(Remix.chat_3_line), findsOneWidget);
    expect(find.byIcon(Icons.notifications_off), findsOneWidget);
    expect(find.byIcon(Icons.phone_outlined), findsOneWidget);
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);

    final bioY = tester.getCenter(find.text('bio line')).dy;
    final messageY = tester.getCenter(find.text('Message')).dy;
    final usernameY = tester.getCenter(find.text('@Alice')).dy;
    final nprofileY = tester.getCenter(find.text('nprofile')).dy;
    expect(messageY, greaterThan(bioY));
    expect(usernameY, greaterThan(messageY));
    expect(nprofileY, greaterThan(usernameY));

    final messageX = tester.getCenter(find.text('Message')).dx;
    final muteX = tester.getCenter(find.text('Mute')).dx;
    final callX = tester.getCenter(find.text('Call')).dx;
    final videoX = tester.getCenter(find.text('Video')).dx;
    expect(messageX, lessThan(muteX));
    expect(muteX, lessThan(callX));
    expect(callX, lessThan(videoX));
  });

  testWidgets('compact action row fits a narrow phone without overflow',
      (tester) async {
    await pumpProfile(tester, size: const Size(360, 800));

    for (final label in ['Message', 'Mute', 'Call', 'Video']) {
      expect(find.text(label), findsOneWidget);
      expect(
        tester.getSize(actionButton(label).first).height,
        ChatmeNavCapsule.height,
      );
      expect(
        tester.getRect(actionButton(label).first).right,
        lessThanOrEqualTo(340),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Message opens the room chat with this contact', (tester) async {
    await pumpProfile(tester);

    await tester.tap(find.text('Message'));
    await tester.pump(const Duration(milliseconds: 100));
    await drainRoomIo(tester);

    expect(find.byType(ChatDetailScreen), findsOneWidget);
    final screen = tester.widget<ChatDetailScreen>(find.byType(ChatDetailScreen));
    expect(screen.contact.pubkey, 'peer');
    expect(screen.contact.name, 'Alice');
    expect(screen.relayManager, same(relayManager));

    Navigator.of(tester.element(find.byType(ChatDetailScreen))).pop();
    await tester.pump(const Duration(seconds: 1));
    await drainRoomIo(tester);
    expect(find.byType(ChatDetailScreen), findsNothing);
  });

  testWidgets('Mute uses the Chats dialog and changes only the icon when muted',
      (tester) async {
    await pumpProfile(tester);

    await tester.tap(find.text('Mute'));
    await tester.pump();
    expect(find.text('Mute message notifications'), findsOneWidget);
    expect(find.text('8 hours'), findsOneWidget);
    expect(find.text('1 week'), findsOneWidget);
    expect(find.text('Always'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pump();
    await flushMuteWrite(tester);
    expect(find.text('Mute message notifications'), findsNothing);
    expect(ChatMuteStore.isMuted('peer'), isTrue);
    expect(find.byIcon(Icons.notifications_active), findsOneWidget);
    expect(find.byIcon(Icons.notifications_off), findsNothing);
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Unmute'), findsNothing);

    // Same behavior as Chats: muted peer unmutes on tap, no dialog.
    await tester.tap(find.text('Mute'));
    await tester.pump();
    await flushMuteWrite(tester);
    expect(find.text('Mute message notifications'), findsNothing);
    expect(ChatMuteStore.isMuted('peer'), isFalse);
    expect(find.byIcon(Icons.notifications_off), findsOneWidget);
    expect(find.byIcon(Icons.notifications_active), findsNothing);
    expect(find.text('Mute'), findsOneWidget);
  });

  testWidgets('Call and Video start CallScreen with the matching media type',
      (tester) async {
    final pushedRoutes = await pumpProfile(tester);

    await tester.tap(find.text('Call'));
    await tester.pump();
    expect(find.byType(_FakeCallScreen), findsOneWidget);
    expect(pushedRoutes.last, isA<PageRoute>());
    expect((pushedRoutes.last as PageRoute<dynamic>).fullscreenDialog, isTrue);
    expect(CallManager.instance.activePeerPubkey, 'peer');
    expect(CallManager.instance.activePeerName, 'Alice');
    expect(CallManager.instance.mediaType, CallMediaType.voice);
    expect(CallManager.instance.isVideoCall, isFalse);

    Navigator.of(tester.element(find.byType(_FakeCallScreen))).pop();
    await tester.pump(const Duration(seconds: 1));
    CallManager.instance.clearIdleSession();

    await tester.tap(find.text('Video'));
    await tester.pump();
    expect(find.byType(_FakeCallScreen), findsOneWidget);
    expect(pushedRoutes.last, isA<PageRoute>());
    expect((pushedRoutes.last as PageRoute<dynamic>).fullscreenDialog, isTrue);
    expect(CallManager.instance.activePeerPubkey, 'peer');
    expect(CallManager.instance.mediaType, CallMediaType.video);
    expect(CallManager.instance.isVideoCall, isTrue);

    Navigator.of(tester.element(find.byType(_FakeCallScreen))).pop();
    await tester.pump(const Duration(seconds: 1));
    CallManager.instance.clearIdleSession();
  });

  test('wiring: Message returns to a room that is already open', () {
    final source =
    File('lib/ui/contacts/contact_profile.dart').readAsStringSync();
    expect(
      source.contains('ChatScreenRegistry.find(current.pubkey) != null'),
      isTrue,
    );
  });
}
