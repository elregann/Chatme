import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/chat_manager.dart';
import 'package:chatme/core/crypto/nip04.dart';
import 'package:chatme/core/utils/relay_history_backfill.dart';
import 'package:chatme/core/utils/sync_gate.dart';
import 'package:chatme/models/chat_message.dart';
import 'package:chatme/models/contact.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:chatme/services/identity_secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

String _key(int n) => n.toRadixString(16).padLeft(64, '0');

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

Map<String, dynamic> _signedNip04Event({
  required String id,
  required String senderPrivkey,
  required String receiverPubkey,
  required String plaintext,
  required int createdAt,
}) {
  final senderPubkey = bip340.getPublicKey(senderPrivkey);
  final ciphertext = Nip04.encrypt(plaintext, senderPrivkey, receiverPubkey);
  return {
    'id': id,
    'kind': 4,
    'pubkey': senderPubkey,
    'created_at': createdAt,
    'tags': [
      ['p', receiverPubkey],
    ],
    'content': ciphertext,
    'sig': '00' * 64,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late InMemoryIdentitySecretStore secretStore;
  final myPrivkey = _key(1);
  final myPubkey = bip340.getPublicKey(myPrivkey);
  final peerPrivkey = _key(2);
  final peerPubkey = bip340.getPublicKey(peerPrivkey);
  const relayUrl = 'wss://relay.backfill.test';

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_backfill_int_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    await Hive.openBox('chats');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox('processed_events');
    await Hive.openBox('profile_pics');
    await Hive.openBox('profile_meta');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    SyncGate.resetForTest();
    await Hive.box('chats').clear();
    await Hive.box<ChatMessage>('chat_msgs').clear();
    await Hive.box<Contact>('contacts').clear();
    await Hive.box('processed_events').clear();
    final settings = Hive.box('settings');
    await settings.clear();
    secretStore = InMemoryIdentitySecretStore();
    AppSettings.instance.setIdentitySecretStoreForTest(secretStore);
    await secretStore.write(privkey: myPrivkey, mnemonic: '');
    await settings.put('my_pubkey', myPubkey);

    AppSettings.instance.myPrivkey = myPrivkey;
    AppSettings.instance.myPubkey = myPubkey;
    ChatManager.instance.resetAliasIndex();
  });

  RelayManager startRestore(
    _FakeWebSocketChannel channel,
    String subscriptionId, {
    Duration pageDelay = Duration.zero,
  }) {
    final relay = RelayManager(
      historyBackfill: RelayHistoryBackfill(pageSize: 2, maxPages: 10),
      backfillPageDelay: pageDelay,
    );
    relay.registerTestChannel(relayUrl, channel, subscriptionId: subscriptionId);
    relay.sendSubscriptionsForTest(relayUrl, myPubkey, 0);
    return relay;
  }

  test('fresh sync (latestTime == 0) starts backfill pagination and pulls >30 day history', () async {
    final channel = _FakeWebSocketChannel();
    final relay = startRestore(channel, 'sub_restore');

    // Expect _incoming, _outgoing, _profiles, bf_in_0, bf_out_0
    final sentDecoded = channel.sink.sent.map((s) => jsonDecode(s) as List).toList();
    final backfillReqs = sentDecoded
        .where((m) => m[0] == 'REQ' && m[1].toString().contains('_bf_'))
        .toList();
    expect(backfillReqs, hasLength(2));
    expect(backfillReqs[0][1], 'sub_restore_bf_in_0');
    expect(backfillReqs[1][1], 'sub_restore_bf_out_0');

    // Simulate 90-day-old and 120-day-old messages arriving on bf_in_0
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ts90d = nowSec - (90 * 86400);
    final ts120d = nowSec - (120 * 86400);

    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_restore_bf_in_0',
        _signedNip04Event(
          id: 'evt_90d',
          senderPrivkey: peerPrivkey,
          receiverPubkey: myPubkey,
          plaintext: 'message from 90 days ago',
          createdAt: ts90d,
        ),
      ]),
      relayUrl,
    );
    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_restore_bf_in_0',
        _signedNip04Event(
          id: 'evt_120d',
          senderPrivkey: peerPrivkey,
          receiverPubkey: myPubkey,
          plaintext: 'message from 120 days ago',
          createdAt: ts120d,
        ),
      ]),
      relayUrl,
    );

    // EOSE on page 0 -> should CLOSE page 0 and send page 1 with until = ts120d
    channel.sink.sent.clear();
    await relay.handleDataForTest(
      jsonEncode(['EOSE', 'sub_restore_bf_in_0']),
      relayUrl,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final afterEose = channel.sink.sent.map((s) => jsonDecode(s) as List).toList();
    expect(afterEose.any((m) => m[0] == 'CLOSE' && m[1] == 'sub_restore_bf_in_0'), isTrue);
    final page1 = afterEose.firstWhere((m) => m[0] == 'REQ' && m[1] == 'sub_restore_bf_in_1');
    expect((page1[2] as Map)['until'], ts120d);

    // Wait for drain to finish
    await relay.drainEventsForTest();

    // Verify both old messages were saved as read history with 0 unread count
    final chatKey = ChatManager.instance.getChatKey(myPubkey, peerPubkey);
    final msg90 = ChatManager.instance.getMessageByIdSync('evt_90d', chatKey);
    final msg120 = ChatManager.instance.getMessageByIdSync('evt_120d', chatKey);
    expect(msg90, isNotNull);
    expect(msg90!.plaintext, 'message from 90 days ago');
    expect(msg90.status, 'read');
    expect(msg120, isNotNull);
    expect(msg120!.status, 'read');

    final contact = Hive.box<Contact>('contacts').get(peerPubkey);
    expect(contact, isNotNull);
    expect(contact!.unreadCount, 0);

    relay.disconnect();
  });

  test('incremental sync (latestTime > 0) does NOT start backfill', () async {
    final relay = RelayManager(
      historyBackfill: RelayHistoryBackfill(pageSize: 2, maxPages: 10),
    );
    final channel = _FakeWebSocketChannel();
    relay.registerTestChannel(relayUrl, channel, subscriptionId: 'sub_inc');

    final latestMs = DateTime.now().millisecondsSinceEpoch - 60000;
    relay.sendSubscriptionsForTest(relayUrl, myPubkey, latestMs);

    final sentDecoded = channel.sink.sent.map((s) => jsonDecode(s) as List).toList();
    final backfillReqs = sentDecoded
        .where((m) => m[0] == 'REQ' && m[1].toString().contains('_bf_'))
        .toList();
    expect(backfillReqs, isEmpty);

    relay.disconnect();
  });

  test('the next page is requested after the page delay, not at once', () async {
    final channel = _FakeWebSocketChannel();
    final relay = startRestore(
      channel,
      'sub_pace',
      pageDelay: const Duration(milliseconds: 200),
    );
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_pace_bf_in_0',
        _signedNip04Event(
          id: 'evt_pace',
          senderPrivkey: peerPrivkey,
          receiverPubkey: myPubkey,
          plaintext: 'old message',
          createdAt: nowSec - 40 * 86400,
        ),
      ]),
      relayUrl,
    );

    channel.sink.sent.clear();
    await relay.handleDataForTest(
      jsonEncode(['EOSE', 'sub_pace_bf_in_0']),
      relayUrl,
    );

    List<List<dynamic>> sent() =>
        channel.sink.sent.map((s) => jsonDecode(s) as List).cast<List<dynamic>>().toList();

    expect(sent().any((m) => m[0] == 'CLOSE'), isTrue);
    expect(sent().any((m) => m[0] == 'REQ'), isFalse);

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(sent().any((m) => m[0] == 'REQ' && m[1] == 'sub_pace_bf_in_1'), isTrue);

    await relay.drainEventsForTest();
    relay.disconnect();
  });

  test('backfilled messages never notify, live ones still do', () async {
    final channel = _FakeWebSocketChannel();
    final relay = startRestore(channel, 'sub_quiet');
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    const missed = '[CALL]:missed:voice:duration:0';

    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_quiet_bf_in_0',
        _signedNip04Event(
          id: 'evt_old_missed',
          senderPrivkey: peerPrivkey,
          receiverPubkey: myPubkey,
          plaintext: missed,
          createdAt: nowSec - 40 * 86400,
        ),
      ]),
      relayUrl,
    );
    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_quiet_incoming',
        _signedNip04Event(
          id: 'evt_live_missed',
          senderPrivkey: peerPrivkey,
          receiverPubkey: myPubkey,
          plaintext: missed,
          createdAt: nowSec,
        ),
      ]),
      relayUrl,
    );
    await relay.drainEventsForTest();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // A missed call claims `notified_<id>` right before it is shown, so the
    // flag tells whether a notification was attempted.
    final settings = Hive.box('settings');
    expect(settings.get('notified_evt_old_missed'), isNull);
    expect(settings.get('notified_evt_live_missed'), true);

    relay.disconnect();
  });

  test('own messages restored by backfill are sent and never re-queued', () async {
    final channel = _FakeWebSocketChannel();
    final relay = startRestore(channel, 'sub_own');
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    await relay.handleDataForTest(
      jsonEncode([
        'EVENT',
        'sub_own_bf_out_0',
        _signedNip04Event(
          id: 'evt_mine_old',
          senderPrivkey: myPrivkey,
          receiverPubkey: peerPubkey,
          plaintext: 'my old message',
          createdAt: nowSec - 60 * 86400,
        ),
      ]),
      relayUrl,
    );
    await relay.drainEventsForTest();

    final chatKey = ChatManager.instance.getChatKey(myPubkey, peerPubkey);
    final saved = ChatManager.instance.getMessageByIdSync('evt_mine_old', chatKey);
    expect(saved, isNotNull);
    expect(saved!.status, 'sent');

    final pending = await ChatManager.instance.getPendingMessages();
    expect(pending.where((m) => m.id == 'evt_mine_old'), isEmpty);

    relay.disconnect();
  });
}
