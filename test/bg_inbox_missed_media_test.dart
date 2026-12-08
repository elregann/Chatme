import 'dart:io';

import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bg_inbox_media_test');
    BgInbox.baseDirectoryOverride = tempDir;
  });

  tearDown(() async {
    BgInbox.baseDirectoryOverride = null;
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('a video missed call survives the background note round trip', () async {
    await BgInbox.recordMissedCall(
      'peervideo',
      eventId: 'event_video',
      mediaType: CallMediaType.video,
    );

    final notes = await BgInbox.takeMissedCalls();

    expect(notes, hasLength(1));
    expect(notes.single.peerPubkey, 'peervideo');
    expect(notes.single.eventId, 'event_video');
    expect(notes.single.mediaType, CallMediaType.video);
  });

  test('a voice note keeps the readable legacy filename', () async {
    await BgInbox.recordMissedCall('peervoice', eventId: 'event_voice');

    final names = await Directory('${tempDir.path}/bg_inbox')
        .list()
        .map((e) => e.uri.pathSegments.last)
        .toList();

    expect(
      names.single,
      startsWith('m_peervoice_'),
    );
    expect(names.single, endsWith('_event_voice'));

    final notes = await BgInbox.takeMissedCalls();
    expect(notes.single.mediaType, CallMediaType.voice);
  });

  test('notes written by an older build are read as voice', () async {
    final inbox = Directory('${tempDir.path}/bg_inbox');
    await inbox.create(recursive: true);
    await File('${inbox.path}/m_peerold_1700000000000_event_old').create();

    final notes = await BgInbox.takeMissedCalls();

    expect(notes, hasLength(1));
    expect(notes.single.eventId, 'event_old');
    expect(notes.single.mediaType, CallMediaType.voice);
  });

  test('a missed call note defaults to voice when no media is given', () async {
    const note = MissedCallNote(
      peerPubkey: 'peer',
      eventId: 'event',
      timestampMs: 1,
    );

    expect(note.mediaType, CallMediaType.voice);
  });
}
