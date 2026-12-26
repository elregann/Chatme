import 'dart:async';
import 'dart:io';

import 'package:chatme/chat_manager.dart';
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
import 'package:chatme/services/chat_reply.dart';
import 'package:chatme/services/global_people_search.dart';
import 'package:chatme/services/profile_search_service.dart';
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
    tempDir = await Directory.systemTemp.createTemp('chatme_search_reset');
    // Keep the room's mark-as-read on real files: path_provider is not
    // implemented in widget tests and a failed call leaves pending Hive
    // writes that stall the test harness.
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

  setUp(() async {
    ChatScreenRegistry.clear();
    AppSettings.instance.myPubkey = 'me';
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<String>(ChatDrafts.boxName).clear();
    await Hive.box<int>(ChatMuteStore.boxName).clear();
    await Hive.box<int>(ChatPinStore.boxName).clear();
  });

  GlobalPeopleSearch makeSearch(
    Future<List<Map<String, String>>> Function(String query) directory,
  ) {
    return GlobalPeopleSearch(
      profileSearch: ProfileSearchService(
        relays: () => const [],
        connect: (_) => _FakeConnection(),
      ),
      directorySearch: directory,
      debounceDuration: Duration.zero,
    );
  }

  Future<void> seedChat(
    WidgetTester tester, {
    required String pubkey,
    required String name,
    required String message,
  }) async {
    await tester.runAsync(() async {
      await Hive.box<Contact>('contacts').put(
        pubkey,
        Contact(
          pubkey: pubkey,
          name: name,
          isSaved: true,
          lastMessage: message,
          lastChatTime: 10,
        ),
      );
      await Hive.box('chats').put(pubkey, 10);
      final chatKey = ChatManager.instance.getChatKey('me', pubkey);
      await Hive.box<ChatMessage>('chat_msgs').put(
        ChatManager.messageStorageKey(chatKey, 'm1'),
        ChatMessage(
          id: 'm1',
          senderPubkey: pubkey,
          receiverPubkey: 'me',
          content: message,
          plaintext: message,
          timestamp: 100,
          chatKey: chatKey,
          status: 'sent',
        ),
      );
    });
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpChats(WidgetTester tester, GlobalPeopleSearch search) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: ChatsScreen(
        relayManager: RelayManager(),
        globalPeopleSearch: search,
      ),
    ));
    await settle(tester);
  }

  Future<void> enterQuery(
    WidgetTester tester,
    GlobalPeopleSearch search,
    String query,
  ) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() async {
      for (var i = 0;
          i < 40 &&
              (search.isSearching ||
                  (query.trim().length >= 2 && search.results.isEmpty));
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await settle(tester);
  }

  /// The room's mark-as-read walks real files. Inside a widget test it
  /// advances only one I/O turn at a time, so alternate real async with frames
  /// until that chain drains; otherwise pending Hive writes stall teardown.
  Future<void> drainRoomIo(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // Flush on the real async zone so any Hive write queued by the room's
    // mark-as-read finishes before this test's fake-async zone is torn down.
    await tester.runAsync(() async {
      await Hive.box<ChatMessage>('chat_msgs').flush();
      await Hive.box<Contact>('contacts').flush();
      await Hive.box('chats').flush();
      await Hive.box('settings').flush();
    });
    await tester.pump();
  }

  /// Taps an entry that pushes ChatDetailScreen, then pops back to ChatsScreen.
  Future<void> enterRoomAndGoBack(
    WidgetTester tester,
    Finder chatEntry,
  ) async {
    await tester.tap(chatEntry);
    await tester.pump(const Duration(milliseconds: 100));
    await drainRoomIo(tester);
    expect(find.byType(ChatDetailScreen), findsOneWidget);

    Navigator.of(tester.element(find.byType(ChatDetailScreen))).pop();
    await tester.pump(const Duration(seconds: 1));
    await drainRoomIo(tester);
    expect(find.byType(ChatDetailScreen), findsNothing);
    expect(find.byType(ChatsScreen), findsOneWidget);
  }

  void expectSearchCleared(WidgetTester tester, GlobalPeopleSearch search) {
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
    expect(find.byKey(const Key('chatme-search-clear')), findsNothing);
    expect(search.query, isEmpty);
    expect(search.results, isEmpty);
    expect(search.isSearching, isFalse);
    expect(find.text('GLOBAL SEARCH'), findsNothing);
    expect(find.textContaining('No results for'), findsNothing);
    expect(find.byKey(const Key('chatme-search-bar')), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
  }

  testWidgets('opening a chat from the chat list clears search before going back',
      (tester) async {
    final search = makeSearch((query) async => [
          {'username': 'alice', 'pubkey': 'a' * 64, 'source': 'Chatme'},
        ]);
    await seedChat(
      tester,
      pubkey: 'local1',
      name: 'Alice Local',
      message: 'aloha there',
    );
    await pumpChats(tester, search);

    await enterQuery(tester, search, 'al');
    expect(find.text('GLOBAL SEARCH'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('Alice Local'), findsWidgets);
    expect(find.text('MESSAGES'), findsOneWidget);

    await enterRoomAndGoBack(tester, find.text('Alice Local').first);

    expectSearchCleared(tester, search);
    expect(find.text('alice'), findsNothing);
    expect(find.text('Alice Local'), findsOneWidget);
    expect(find.text('MESSAGES'), findsNothing);
    search.dispose();
  });

  testWidgets('opening a chat from a message result clears search',
      (tester) async {
    final search = makeSearch((query) async => const []);
    await seedChat(
      tester,
      pubkey: 'local1',
      name: 'Alice Local',
      message: 'aloha there',
    );
    await pumpChats(tester, search);

    await enterQuery(tester, search, 'al');
    expect(find.text('MESSAGES'), findsOneWidget);
    final messageTile = find.byWidgetPredicate(
      (widget) => widget is ListTile && widget.dense == true,
    );
    expect(messageTile, findsOneWidget);

    await enterRoomAndGoBack(tester, messageTile);

    expectSearchCleared(tester, search);
    expect(find.text('MESSAGES'), findsNothing);
    search.dispose();
  });

  testWidgets('opening a chat from a global person clears search',
      (tester) async {
    final search = makeSearch((query) async => [
          {'username': 'alice', 'pubkey': 'a' * 64, 'source': 'Chatme'},
        ]);
    await pumpChats(tester, search);

    await enterQuery(tester, search, 'al');
    expect(find.text('GLOBAL SEARCH'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);

    await enterRoomAndGoBack(tester, find.text('alice'));

    expectSearchCleared(tester, search);
    expect(find.text('alice'), findsNothing);
    search.dispose();
  });

  testWidgets('in-flight global results cannot reappear after entering a room',
      (tester) async {
    final pending = Completer<List<Map<String, String>>>();
    final search = makeSearch((query) => pending.future);
    await seedChat(
      tester,
      pubkey: 'local1',
      name: 'Alice Local',
      message: 'aloha there',
    );
    await pumpChats(tester, search);

    await tester.enterText(find.byType(TextField), 'al');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(search.query, 'al');
    expect(search.isSearching, isTrue);

    await enterRoomAndGoBack(tester, find.text('Alice Local').first);
    expectSearchCleared(tester, search);

    // The stale request finishing later must not resurrect the search.
    pending.complete([
      {'username': 'alice', 'pubkey': 'a' * 64, 'source': 'Chatme'},
    ]);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await settle(tester);

    expectSearchCleared(tester, search);
    expect(find.text('alice'), findsNothing);
    search.dispose();
  });
}
