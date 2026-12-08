import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a pending incoming call defaults to voice', () {
    final pending = PendingIncomingCall(
      callerPubkey: 'peer',
      callerName: 'Peer',
      callerColor: Colors.blue,
      remoteSdp: 'v=0',
    );

    expect(pending.mediaType, CallMediaType.voice);
  });

  test('a pending incoming call keeps its video media type', () {
    final pending = PendingIncomingCall(
      callerPubkey: 'peer',
      callerName: 'Peer',
      callerColor: Colors.blue,
      remoteSdp: 'v=0',
      mediaType: CallMediaType.video,
    );

    expect(pending.mediaType, CallMediaType.video);
  });

  test('the manager starts every session as a voice call', () {
    expect(CallManager.instance.mediaType, CallMediaType.voice);
    expect(CallManager.instance.isVideoCall, isFalse);
  });
}
