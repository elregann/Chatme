import 'dart:async';
import 'dart:io';

import 'package:chatme/chat_manager.dart';
import 'package:chatme/models/call_log.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/core/utils/time_utils.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/room_chat.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/chat_drafts.dart';
import 'package:chatme/services/chat_mute_store.dart';
import 'package:chatme/services/global_people_search.dart';
import 'package:chatme/services/profile_search_service.dart';
import 'package:chatme/tab_chat.dart';
import 'package:chatme/widgets/user_avatar.dart';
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

class _FakeConnection implements SearchRelayConnection {
  final _controller = StreamController<dynamic>();
  @override
  Stream<dynamic> get stream => _controller.stream;
  @override
  void send(String data) {}
  @override
  Future<void> close() async {
    await _controller.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    FlutterLocalNotificationsPlatform.instance = _SilentNotifications();
    tempDir = await Directory.systemTemp.createTemp('chatme_chats_global_search');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CallLogAdapter());
    await Hive.openBox('settings');
    await Hive.box('settings').put('my_pubkey', 'me');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<CallLog>('call_logs');
    await Hive.openBox<String>(ChatDrafts.boxName);
    await Hive.openBox<int>(ChatMuteStore.boxName);
  });

  tearDownAll(() async {
    await Hive.close()
        .timeout(const Duration(seconds: 2), onTimeout: () => <void>[]);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    AppSettings.instance.myPubkey = 'me';
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<String>(ChatDrafts.boxName).clear();
    await Hive.box<int>(ChatMuteStore.boxName).clear();
  });

  GlobalPeopleSearch makeSearch(
    Future<List<Map<String, String>>> Function(String query) directory, {
    Duration debounce = Duration.zero,
  }) {
    return GlobalPeopleSearch(
      profileSearch: ProfileSearchService(
        relays: () => const [],
        connect: (_) => _FakeConnection(),
      ),
      directorySearch: directory,
      debounceDuration: debounce,
    );
  }

  const debounceTick = Duration(milliseconds: 1);

  Future<void> enterQuery(
    WidgetTester tester,
    GlobalPeopleSearch search,
    String query,
  ) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pump();
    await tester.pump(debounceTick);
    await tester.runAsync(() async {
      for (var i = 0;
          i < 40 &&
              (search.isSearching ||
                  (query.trim().length >= 2 && search.results.isEmpty));
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets(
      'shows global people first (max 3, Show more), keeps contacts/chats/messages order',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final search = makeSearch((query) async => [
          for (var i = 0; i < 4; i++)
            {
              'username': 'user$i',
              'pubkey': '${i + 1}${'0' * 63}',
              'source': 'Chatme',
            }
        ]);

    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        'local1',
        Contact(
          pubkey: 'local1',
          name: 'user local',
          isSaved: true,
          lastMessage: 'hi',
          lastChatTime: 1,
        ),
      );
      await Hive.box('chats').put('local1', 1);
      await Hive.box<ChatMessage>('chat_msgs').put(
        ChatManager.messageStorageKey('chat_local1_me', 'm1'),
        ChatMessage(
          id: 'm1',
          senderPubkey: 'local1',
          receiverPubkey: 'me',
          content: 'user hello',
          plaintext: 'user hello',
          timestamp: 100,
          chatKey: 'chat_local1_me',
          status: 'sent',
        ),
      );
    });

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    await enterQuery(tester, search, 'user');

    expect(search.query, 'user');
    expect(find.text('GLOBAL SEARCH'), findsOneWidget);

    // Only 3 rows plus Show more.
    expect(find.text('user0'), findsOneWidget);
    expect(find.text('user1'), findsOneWidget);
    expect(find.text('user2'), findsOneWidget);
    expect(find.text('user3'), findsNothing);
    expect(find.text('Show more'), findsOneWidget);
    expect(find.text('Show less'), findsNothing);

    // Global row matches the CONTACTS row shown in Chats search:
    // avatar radius 26, bold 16 name, 14 secondary npub in the preview spot.
    final globalTile = tester.widget<ListTile>(
      find.ancestor(of: find.text('user0'), matching: find.byType(ListTile)).first,
    );
    expect(globalTile.leading, isA<UserAvatar>());
    expect((globalTile.leading! as UserAvatar).radius, 26);
    final contactsTitleStyle =
        tester.firstWidget<Text>(find.text('user local')).style;
    expect((globalTile.title! as Text).style, contactsTitleStyle);
    final npubText = tester.widget<Text>(
      find.text(AppSettings.formatDisplayName('1${'0' * 63}')),
    );
    final contactsPreviewStyle =
        tester.firstWidget<Text>(find.text('hi')).style;
    expect(npubText.style, contactsPreviewStyle);
    expect(npubText.style?.fontSize, 14);
    expect(npubText.style?.color, ChatmeColors.textSecondary);
    expect(npubText.style?.fontFamily, isNull);
    expect(globalTile.trailing, isNull);

    // Show more/less uses the same font as the CONTACTS row time label.
    final toggleTopLeft = tester.getTopLeft(find.text('Show more'));
    final headerTopLeft = tester.getTopLeft(find.text('GLOBAL SEARCH'));
    expect(toggleTopLeft.dy, headerTopLeft.dy);
    expect(toggleTopLeft.dx, greaterThan(headerTopLeft.dx));
    final timeStyle = tester.firstWidget<Text>(
      find.text(TimeUtils.formatTimeHumanized(1)),
    ).style;
    final toggleStyle = tester.widget<Text>(find.text('Show more')).style;
    expect(toggleStyle, timeStyle);
    expect(toggleStyle?.fontSize, 11);
    expect(toggleStyle?.color, ChatmeColors.textMuted);
    expect(toggleStyle?.fontWeight, isNull);
    expect(toggleStyle?.letterSpacing, isNull);
    expect(
      find.ancestor(of: find.text('Show more'), matching: find.byType(TextButton)),
      findsNothing,
    );
    final toggleGesture = tester.widget<GestureDetector>(
      find.ancestor(
          of: find.text('Show more'), matching: find.byType(GestureDetector)).first,
    );
    expect(toggleGesture.onTap, isNotNull);
    expect(toggleGesture.behavior, HitTestBehavior.opaque);

    // Existing sections still present and in the original relative order.
    expect(find.text('CONTACTS'), findsOneWidget);
    expect(find.text('CHATS'), findsOneWidget);
    expect(find.text('MESSAGES'), findsOneWidget);
    final globalY = tester.getTopLeft(find.text('GLOBAL SEARCH')).dy;
    final contactsY = tester.getTopLeft(find.text('CONTACTS')).dy;
    final chatsY = tester.getTopLeft(find.text('CHATS')).dy;
    final messagesY = tester.getTopLeft(find.text('MESSAGES')).dy;
    expect(globalY, lessThan(contactsY));
    expect(contactsY, lessThan(chatsY));
    expect(chatsY, lessThan(messagesY));

    await tester.ensureVisible(find.text('Show more'));
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text('user3'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
    expect(
      tester.widget<Text>(find.text('Show less')).style,
      timeStyle,
    );
    expect(tester.getTopLeft(find.text('Show less')).dy, headerTopLeft.dy);
    expect(tester.getTopLeft(find.text('Show less')).dx, greaterThan(headerTopLeft.dx));

    // Tapping Show less collapses back to 3 rows.
    await tester.tap(find.text('Show less'));
    await tester.pumpAndSettle();
    expect(find.text('user3'), findsNothing);
    expect(find.text('Show more'), findsOneWidget);
    expect(find.text('Show less'), findsNothing);

    search.dispose();
  });

  testWidgets('short/empty query and no results hide the global section',
      (tester) async {
    final search = makeSearch((query) async => const []);

    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        'local1',
        Contact(
          pubkey: 'local1',
          name: 'user local',
          isSaved: true,
          lastMessage: 'hi',
          lastChatTime: 1,
        ),
      );
    });

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    await enterQuery(tester, search, 'u');
    expect(find.text('GLOBAL SEARCH'), findsNothing);

    await enterQuery(tester, search, 'zzzz');
    expect(find.text('GLOBAL SEARCH'), findsNothing);

    await enterQuery(tester, search, '');
    expect(find.text('GLOBAL SEARCH'), findsNothing);
    expect(search.results, isEmpty);
    expect(search.isSearching, isFalse);

    search.dispose();
  });

  testWidgets('shows small searching indicator while waiting for results',
      (tester) async {
    final completer = Completer<List<Map<String, String>>>();
    final search = makeSearch((query) => completer.future);

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'us');
    await tester.pump();
    await tester.pump(debounceTick);
    await tester.pump();

    expect(find.text('GLOBAL SEARCH'), findsOneWidget);
    expect(find.text('Searching...'), findsOneWidget);

    completer.complete(const []);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    expect(find.text('GLOBAL SEARCH'), findsNothing);

    search.dispose();
  });

  testWidgets('does not query on every keystroke (debounced)', (tester) async {
    final queries = <String>[];
    final search = makeSearch((query) async {
      queries.add(query);
      return const [];
    }, debounce: const Duration(milliseconds: 500));

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    for (final text in ['u', 'us', 'use', 'user']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Each keystroke reset the debounce, so nothing has been queried yet.
    expect(queries, isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(queries, ['user']);
    expect(search.query, 'user');

    search.dispose();
  });

  testWidgets('cancels stale results when the query changes', (tester) async {
    final aliceDone = Completer<List<Map<String, String>>>();
    final bobDone = Completer<List<Map<String, String>>>();
    final search = makeSearch((query) {
      return query == 'al' ? aliceDone.future : bobDone.future;
    });

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'al');
    await tester.pump(debounceTick);
    expect(search.isSearching, isTrue);

    // Change the query before the first request finishes.
    await tester.enterText(find.byType(TextField), 'bo');
    await tester.pump(debounceTick);

    // Old response arrives late: must be ignored.
    aliceDone.complete([
      {'username': 'alice', 'pubkey': 'a' * 64, 'source': 'Chatme'},
    ]);
    await tester.pump();
    expect(find.text('alice'), findsNothing);

    // Only the current query's results show up.
    bobDone.complete([
      {'username': 'bob', 'pubkey': 'b' * 64, 'source': 'Chatme'},
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('bob'), findsOneWidget);
    expect(search.isSearching, isFalse);

    search.dispose();
  });

  testWidgets('tapping a global person opens ChatDetailScreen like Contacts',
      (tester) async {
    final search = makeSearch((query) async => [
          {'username': 'alice', 'pubkey': 'a' * 64, 'source': 'Chatme'},
        ]);

    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await tester.pumpAndSettle();

    await enterQuery(tester, search, 'al');
    expect(find.text('alice'), findsOneWidget);

    await tester.tap(find.text('alice'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ChatDetailScreen), findsOneWidget);
    final screen = tester.widget<ChatDetailScreen>(find.byType(ChatDetailScreen));
    expect(screen.contact.pubkey, 'a' * 64);
    expect(screen.contact.name, 'alice');
    expect(screen.contact.isSaved, isFalse);
    expect(screen.contact.globalId, 'alice');

    search.dispose();
  });
}
