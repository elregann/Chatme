// relay_resilience_test.dart
//
// Guards the background-relay contract:
//  - a relay that drops must keep reconnecting (no 10-attempt give-up),
//  - a dead socket is recovered even when the manager is already initialized,
//  - a network change reconnects only the dead sockets,
//  - resume re-sends the REQs with the local `since` so missed messages arrive,
//    with a short throttle so lifecycle flapping cannot spam the relays.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final List<String> sent = [];
  bool closed = false;

  @override
  void add(dynamic data) {
    sent.add(data.toString());
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {
    await for (final item in stream) {
      add(item);
    }
  }

  @override
  Future close([int? closeCode, String? closeReason]) async {
    closed = true;
  }

  @override
  Future get done => Future.value();
}

class _FakeWebSocketChannel implements WebSocketChannel {
  final StreamController<dynamic> _incoming = StreamController<dynamic>();
  @override
  final _FakeWebSocketSink sink = _FakeWebSocketSink();

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  const myPubkey =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const peerPubkey =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const relayUrl = 'wss://relay.one.test';
  const relayUrl2 = 'wss://relay.two.test';

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_relay_resilience');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox('chat_msgs');
    await Hive.openBox('processed_events');
    await Hive.openBox<String>('profile_pictures');
    await Hive.openBox('profile_meta');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    SyncGate.resetForTest();
    await Hive.box('settings').clear();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('processed_events').clear();
    AppSettings.instance.myPubkey = myPubkey;
    AppSettings.instance.inboxRelays = [relayUrl];
    AppSettings.instance.otherRelays = [];
    AppSettings.instance.searchRelays = [];
  });

  test('connectIfNeeded brings back a socket after the manager initialized',
      () async {
    final calls = <String>[];
    final relay = RelayManager(
      connectOverride: (url, pubkey, latestTime) async => calls.add(url),
    );
    addTearDown(relay.disconnect);
    relay.markInitializedForTest();

    relay.connectIfNeeded();
    await Future<void>.delayed(Duration.zero);

    expect(calls, [relayUrl]);
  });

  test('network change reconnects the dead relay and leaves the healthy one',
      () async {
    AppSettings.instance.inboxRelays = [relayUrl, relayUrl2];
    final calls = <String>[];
    final relay = RelayManager(
      connectOverride: (url, pubkey, latestTime) async => calls.add(url),
    );
    addTearDown(relay.disconnect);
    relay.markInitializedForTest();

    final healthy = _FakeWebSocketChannel();
    relay.registerTestChannel(relayUrl, healthy, subscriptionId: 'sub_net');

    relay.onNetworkChanged();
    await Future<void>.delayed(Duration.zero);

    expect(calls, [relayUrl2]);
    expect(healthy.sink.closed, isFalse);
  });

  test('reconnect keeps trying after the old ten-attempt limit', () {
    fakeAsync((async) {
      final calls = <String>[];
      final relay = RelayManager(
        connectOverride: (url, pubkey, latestTime) async => calls.add(url),
      );
      final channel = _FakeWebSocketChannel();
      relay.registerDisconnectedChannelForTest(relayUrl, channel);

      for (var i = 0; i < 12; i++) {
        relay.scheduleReconnectForTest(relayUrl);
        async.elapse(const Duration(seconds: 60));
        async.flushMicrotasks();
      }

      expect(calls.length, 12);
      expect(relay.reconnectAttemptsForTest(relayUrl), 12);
      relay.disconnect();
    });
  });

  test('resume catch-up sends the local since and is throttled', () async {
    final relay = RelayManager(
      connectOverride: (url, pubkey, latestTime) async {},
    );
    addTearDown(relay.disconnect);
    relay.markInitializedForTest();

    final channel = _FakeWebSocketChannel();
    relay.registerTestChannel(relayUrl, channel, subscriptionId: 'sub_resume');

    // Older than the 3-day live window, so the `since` must come from the
    // local history rather than the floor.
    final lastMs =
        DateTime.now().millisecondsSinceEpoch - (4 * 24 * 60 * 60 * 1000);
    await Hive.box<Contact>('contacts').put(
      peerPubkey,
      Contact(pubkey: peerPubkey, name: 'Peer', lastChatTime: lastMs),
    );

    relay.refreshSubscriptionsAfterResume();

    final requests = channel.sink.sent
        .map((s) => jsonDecode(s) as List)
        .where((m) => m[0] == 'REQ')
        .toList();
    final incoming =
        requests.firstWhere((m) => m[1] == 'sub_resume_incoming');
    final filter = incoming[2] as Map;
    expect(filter['since'], (lastMs ~/ 1000) - 3600);
    expect(relay.lastResumeCatchUpForTest, isNotNull);

    // Lifecycle flapping inside the throttle window must not send again.
    channel.sink.sent.clear();
    relay.refreshSubscriptionsAfterResume();
    expect(channel.sink.sent, isEmpty);
  });

  test('resume catch-up does nothing without local history', () async {
    final relay = RelayManager(
      connectOverride: (url, pubkey, latestTime) async {},
    );
    addTearDown(relay.disconnect);
    relay.markInitializedForTest();

    final channel = _FakeWebSocketChannel();
    relay.registerTestChannel(relayUrl, channel, subscriptionId: 'sub_empty');

    relay.refreshSubscriptionsAfterResume();

    expect(channel.sink.sent, isEmpty);
  });

  test('resume catch-up stays quiet while the initial sync gate is open',
      () async {
    SyncGate.start('test');
    addTearDown(SyncGate.resetForTest);

    final relay = RelayManager(
      connectOverride: (url, pubkey, latestTime) async {},
    );
    addTearDown(relay.disconnect);
    relay.markInitializedForTest();

    final channel = _FakeWebSocketChannel();
    relay.registerTestChannel(relayUrl, channel, subscriptionId: 'sub_gate');

    final lastMs = DateTime.now().millisecondsSinceEpoch - 60000;
    await Hive.box<Contact>('contacts').put(
      peerPubkey,
      Contact(pubkey: peerPubkey, name: 'Peer', lastChatTime: lastMs),
    );

    relay.refreshSubscriptionsAfterResume();

    expect(channel.sink.sent, isEmpty);
  });
}
