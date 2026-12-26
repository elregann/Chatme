import 'dart:io';

import 'package:chatme/services/chat_pin_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _Chat {
  _Chat(this.pubkey, this.time);
  final String pubkey;
  int time;
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chatme_pins_');
    Hive.init(dir.path);
    await Hive.openBox<int>(ChatPinStore.boxName);
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  List<String> sorted(List<_Chat> chats, {bool pinsFirst = true}) {
    ChatPinStore.sortChats<_Chat>(
      chats,
      pubkeyOf: (c) => c.pubkey,
      timeOf: (c) => c.time,
      pinsFirst: pinsFirst,
    );
    return chats.map((c) => c.pubkey).toList();
  }

  test('nothing is pinned by default', () {
    expect(ChatPinStore.isPinned('a'), isFalse);
    expect(ChatPinStore.count, 0);
  });

  test('pin and unpin change the revision and the state', () async {
    var bumps = 0;
    ChatPinStore.revision.addListener(() => bumps++);

    expect(await ChatPinStore.pin('a', nowMs: 10), isTrue);
    expect(ChatPinStore.isPinned('a'), isTrue);
    expect(bumps, 1);

    await ChatPinStore.unpin('a');
    expect(ChatPinStore.isPinned('a'), isFalse);
    expect(bumps, 2);

    await ChatPinStore.unpin('a');
    expect(bumps, 2);
  });

  test('at most five chats can be pinned and the sixth changes nothing',
      () async {
    for (var i = 1; i <= 5; i++) {
      expect(await ChatPinStore.pin('p$i', nowMs: i), isTrue);
    }
    expect(await ChatPinStore.pin('p6', nowMs: 6), isFalse);
    expect(ChatPinStore.isPinned('p6'), isFalse);
    expect(ChatPinStore.count, 5);

    expect(await ChatPinStore.pin('p3', nowMs: 99), isTrue);
    expect(ChatPinStore.count, 5);
  });

  test('the newest pin goes on top even if the clock stands still', () async {
    await ChatPinStore.pin('a', nowMs: 100);
    await ChatPinStore.pin('b', nowMs: 100);
    await ChatPinStore.pin('c', nowMs: 50);

    expect(
      sorted([_Chat('a', 1), _Chat('b', 2), _Chat('c', 3), _Chat('d', 999)]),
      ['c', 'b', 'a', 'd'],
    );
  });

  test('messages never move a pinned chat, others follow message time',
      () async {
    await ChatPinStore.pin('old', nowMs: 10);
    final chats = [
      _Chat('old', 5),
      _Chat('x', 100),
      _Chat('y', 300),
      _Chat('z', 200),
    ];
    expect(sorted(chats), ['old', 'y', 'z', 'x']);

    chats.firstWhere((c) => c.pubkey == 'old').time = 1;
    chats.firstWhere((c) => c.pubkey == 'x').time = 10000;
    expect(sorted(chats), ['old', 'x', 'y', 'z']);
  });

  test('pins are ignored when pinsFirst is false', () async {
    await ChatPinStore.pin('old', nowMs: 10);
    expect(
      sorted([_Chat('old', 5), _Chat('x', 100)], pinsFirst: false),
      ['x', 'old'],
    );
  });

  test('pruneMissing frees pins of chats that no longer exist', () async {
    await ChatPinStore.pin('keep', nowMs: 1);
    await ChatPinStore.pin('gone', nowMs: 2);

    await ChatPinStore.pruneMissing((pubkey) => pubkey == 'keep');

    expect(ChatPinStore.isPinned('keep'), isTrue);
    expect(ChatPinStore.isPinned('gone'), isFalse);
  });

  test('without an open box nothing is pinned and pinning is refused',
      () async {
    await Hive.close();
    expect(ChatPinStore.isPinned('a'), isFalse);
    expect(await ChatPinStore.pin('a'), isFalse);
    expect(ChatPinStore.count, 0);
  });
}
