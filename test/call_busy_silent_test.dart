// call_busy_silent_test.dart

import 'dart:io';

import 'package:chatme/call_manager.dart';
import 'package:chatme/core/utils/bg_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const peerB = 'b_pubkey';
  const peerC = 'c_pubkey';

  group('signals from a third person', () {
    test('a signal from the person on the call is accepted', () {
      expect(isForeignCallSignal(activePeer: peerB, sender: peerB), isFalse);
    });

    test('a signal from someone else is foreign', () {
      expect(isForeignCallSignal(activePeer: peerB, sender: peerC), isTrue);
    });

    test('an unknown peer or sender never blocks a signal', () {
      expect(isForeignCallSignal(activePeer: null, sender: peerC), isFalse);
      expect(isForeignCallSignal(activePeer: '', sender: peerC), isFalse);
      expect(isForeignCallSignal(activePeer: peerB, sender: null), isFalse);
      expect(isForeignCallSignal(activePeer: peerB, sender: ''), isFalse);
    });
  });

  group('busy with another contact', () {
    const liveStates = [
      CallState.initializing,
      CallState.ringing,
      CallState.connecting,
      CallState.active,
      CallState.reconnecting,
    ];
    const quietStates = [
      CallState.idle,
      CallState.ending,
      CallState.error,
    ];

    for (final state in liveStates) {
      test('a third caller is ignored while the call is $state', () {
        expect(
          isCallBusyWithAnother(
              state: state, activePeer: peerB, caller: peerC),
          isTrue,
        );
      });

      test('the same contact is still handled while the call is $state', () {
        expect(
          isCallBusyWithAnother(
              state: state, activePeer: peerB, caller: peerB),
          isFalse,
        );
      });
    }

    for (final state in quietStates) {
      test('a new caller is handled normally while the call is $state', () {
        expect(
          isCallBusyWithAnother(
              state: state, activePeer: peerB, caller: peerC),
          isFalse,
        );
      });
    }
  });

  group('active call mark for the background isolate', () {
    late Directory tempDir;

    File markFile() => File(
        '${tempDir.path}${Platform.pathSeparator}bg_inbox${Platform.pathSeparator}active_call');

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('call_busy_silent');
      BgInbox.baseDirectoryOverride = tempDir;
    });

    tearDown(() async {
      BgInbox.baseDirectoryOverride = null;
      await tempDir.delete(recursive: true);
    });

    test('there is no mark before a call', () async {
      expect(await BgInbox.activeCallPeer(), isNull);
    });

    test('the mark names the contact on the call', () async {
      await BgInbox.setCallActive(peerB);
      expect(await BgInbox.activeCallPeer(), peerB);
    });

    test('clearing the mark ends the silence', () async {
      await BgInbox.setCallActive(peerB);
      await BgInbox.setCallActive(null);
      expect(await BgInbox.activeCallPeer(), isNull);
    });

    test('a quick set then clear never leaves a stale mark', () async {
      final set = BgInbox.setCallActive(peerB);
      final clear = BgInbox.setCallActive(null);
      await Future.wait([set, clear]);
      expect(await BgInbox.activeCallPeer(), isNull);
    });

    test('an old mark is ignored so real calls can ring again', () async {
      await BgInbox.setCallActive(peerB);
      final old = DateTime.now()
          .subtract(const Duration(hours: 4))
          .millisecondsSinceEpoch;
      await markFile().writeAsString('$old\n$peerB');
      expect(await BgInbox.activeCallPeer(), isNull);
    });

    test('a half written mark is ignored', () async {
      await BgInbox.setCallActive(peerB);
      await markFile().writeAsString('123');
      expect(await BgInbox.activeCallPeer(), isNull);
    });
  });
}
