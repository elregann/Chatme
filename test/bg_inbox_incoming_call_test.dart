import 'dart:io';

import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bg_inbox_incoming_test');
    BgInbox.baseDirectoryOverride = tempDir;
  });

  tearDown(() async {
    BgInbox.baseDirectoryOverride = null;
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('a ringing video call is read back as video', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);

    final media = await BgInbox.peekIncomingCallMedia('peer1', nowMs: 2000);

    expect(media, CallMediaType.video);
  });

  test('a ringing voice call is read back as voice', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.voice, nowMs: 1000);

    final media = await BgInbox.peekIncomingCallMedia('peer1', nowMs: 2000);

    expect(media, CallMediaType.voice);
  });

  test('nothing recorded gives null', () async {
    expect(await BgInbox.peekIncomingCallMedia('peer1'), isNull);
  });

  test('another contact does not get the record', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);

    expect(
      await BgInbox.peekIncomingCallMedia('peer2', nowMs: 2000),
      isNull,
    );
  });

  test('a record older than the max age is ignored', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);

    expect(
      await BgInbox.peekIncomingCallMedia('peer1', nowMs: 1000 + 61000),
      isNull,
    );
    expect(
      await BgInbox.peekIncomingCallMedia('peer1', nowMs: 1000 + 59000),
      CallMediaType.video,
    );
  });

  test('a newer ring overwrites the older one', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);
    await BgInbox.recordIncomingCall('peer1', CallMediaType.voice, nowMs: 5000);

    expect(
      await BgInbox.peekIncomingCallMedia('peer1', nowMs: 6000),
      CallMediaType.voice,
    );
  });

  test('a malformed file gives null', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);
    final file = File('${tempDir.path}/bg_inbox/incoming_call');
    await file.writeAsString('garbage');

    expect(await BgInbox.peekIncomingCallMedia('peer1', nowMs: 2000), isNull);
  });

  test('a peer with a line break is not recorded', () async {
    await BgInbox.recordIncomingCall('pe\ner', CallMediaType.video, nowMs: 1000);

    expect(await BgInbox.peekIncomingCallMedia('pe', nowMs: 2000), isNull);
  });

  test('clearAll wipes the record', () async {
    await BgInbox.recordIncomingCall('peer1', CallMediaType.video, nowMs: 1000);

    await BgInbox.clearAll();

    expect(await BgInbox.peekIncomingCallMedia('peer1', nowMs: 2000), isNull);
  });
}
