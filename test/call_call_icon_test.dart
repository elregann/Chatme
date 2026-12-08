import 'package:chatme/calls/call_call_icon.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice calls keep the direction arrows', () {
    expect(
      callIconFor(direction: 'missed', mediaType: CallMediaType.voice),
      Icons.call_missed,
    );
    expect(
      callIconFor(direction: 'incoming', mediaType: CallMediaType.voice),
      Icons.call_received,
    );
    expect(
      callIconFor(direction: 'outgoing', mediaType: CallMediaType.voice),
      Icons.call_made,
    );
  });

  test('video calls replace the arrows with a camera icon', () {
    expect(
      callIconFor(direction: 'incoming', mediaType: CallMediaType.video),
      Icons.videocam,
    );
    expect(
      callIconFor(direction: 'outgoing', mediaType: CallMediaType.video),
      Icons.videocam,
    );
    expect(
      callIconFor(direction: 'missed', mediaType: CallMediaType.video),
      Icons.videocam_off,
    );
  });

  test('unknown directions fall back to the outgoing icon', () {
    expect(
      callIconFor(direction: 'other', mediaType: CallMediaType.voice),
      Icons.call_made,
    );
    expect(
      callIconFor(direction: 'other', mediaType: CallMediaType.video),
      Icons.videocam,
    );
  });
}
