import 'dart:io';

import 'package:chatme/services/chat_mute_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chatme_mute_');
    Hive.init(dir.path);
    await Hive.openBox<int>(ChatMuteStore.boxName);
  });

  tearDown(() async {
    if (Hive.isBoxOpen(ChatMuteStore.boxName)) {
      await Hive.box<int>(ChatMuteStore.boxName).close();
    }
    await Hive.close();
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  test('not muted by default', () {
    expect(ChatMuteStore.isMuted('pk1', nowMs: 1000), isFalse);
    expect(ChatMuteStore.mutedUntil('pk1'), isNull);
  });

  test('mute forever stays muted until turned off', () async {
    await ChatMuteStore.muteForever('pk1');

    expect(ChatMuteStore.isMuted('pk1', nowMs: 1000), isTrue);
    expect(ChatMuteStore.isMuted('pk1', nowMs: 9999999999999), isTrue);
    expect(ChatMuteStore.mutedUntil('pk1'), ChatMuteStore.foreverValue);
  });

  test('timed mute expires by itself', () async {
    await ChatMuteStore.muteUntil('pk1', 5000);

    expect(ChatMuteStore.isMuted('pk1', nowMs: 4999), isTrue);
    expect(ChatMuteStore.isMuted('pk1', nowMs: 5000), isFalse);
    expect(ChatMuteStore.isMuted('pk1', nowMs: 9000), isFalse);
  });

  test('expired timed mute is cleared when read', () async {
    final box = Hive.box<int>(ChatMuteStore.boxName);
    await box.put('pk1', 100);

    expect(ChatMuteStore.isMuted('pk1', nowMs: 200), isFalse);
    expect(box.containsKey('pk1'), isFalse);
  });

  test('unmute clears an active mute', () async {
    await ChatMuteStore.muteForever('pk1');
    await ChatMuteStore.unmute('pk1');

    expect(ChatMuteStore.isMuted('pk1', nowMs: 1000), isFalse);
    expect(ChatMuteStore.mutedUntil('pk1'), isNull);
  });

  test('muting one chat does not affect another chat', () async {
    await ChatMuteStore.muteForever('pk1');

    expect(ChatMuteStore.isMuted('pk1', nowMs: 1000), isTrue);
    expect(ChatMuteStore.isMuted('pk2', nowMs: 1000), isFalse);
  });

  test('8 hours and 1 week are stored as expiry timestamps', () async {
    final eightHours = const Duration(hours: 8).inMilliseconds;
    final oneWeek = const Duration(days: 7).inMilliseconds;

    await ChatMuteStore.muteFor('pk1', const Duration(hours: 8), nowMs: 1000);
    expect(
      ChatMuteStore.isMuted('pk1', nowMs: 1000 + eightHours - 1),
      isTrue,
    );
    expect(
      ChatMuteStore.isMuted(
        'pk1',
        nowMs: 1000 + eightHours,
        cleanupExpired: false,
      ),
      isFalse,
    );

    await ChatMuteStore.muteFor('pk2', const Duration(days: 7), nowMs: 1000);
    expect(ChatMuteStore.isMuted('pk2', nowMs: 1000 + oneWeek - 1), isTrue);
    expect(
      ChatMuteStore.isMuted(
        'pk2',
        nowMs: 1000 + oneWeek,
        cleanupExpired: false,
      ),
      isFalse,
    );
  });
}
