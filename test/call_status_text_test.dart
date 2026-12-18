// call_status_text_test.dart

import 'package:chatme/call_manager.dart';
import 'package:chatme/core/utils/call_status_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('callStatusText', () {
    const incoming = CallType.incoming;
    const outgoing = CallType.outgoing;

    test('outgoing stays Calling before an answer arrives', () {
      for (final state in [
        CallState.idle,
        CallState.initializing,
      ]) {
        expect(
          callStatusText(state: state, direction: outgoing),
          'Calling',
          reason: '$state must not show a fake Ringing label',
        );
      }
    });

    test('idle keeps the pre-answer labels', () {
      expect(
        callStatusText(state: CallState.idle, direction: incoming),
        'Incoming Call',
      );
      expect(
        callStatusText(state: CallState.idle, direction: outgoing),
        'Calling',
      );
    });

    test('initializing distinguishes incoming from outgoing', () {
      expect(
        callStatusText(state: CallState.initializing, direction: incoming),
        'Incoming Call',
      );
      expect(
        callStatusText(state: CallState.initializing, direction: outgoing),
        'Calling',
      );
    });

    test('connecting is direction independent', () {
      expect(
        callStatusText(state: CallState.connecting, direction: incoming),
        'Connecting',
      );
      expect(
        callStatusText(state: CallState.connecting, direction: outgoing),
        'Connecting',
      );
    });

    test('active has no label because each surface renders its own timer', () {
      expect(
        callStatusText(state: CallState.active, direction: incoming),
        isNull,
      );
      expect(
        callStatusText(state: CallState.active, direction: outgoing),
        isNull,
      );
    });

    test('reconnecting is direction independent', () {
      expect(
        callStatusText(state: CallState.reconnecting, direction: incoming),
        'Reconnecting',
      );
      expect(
        callStatusText(state: CallState.reconnecting, direction: outgoing),
        'Reconnecting',
      );
    });

    test('ending is the terminal label', () {
      expect(
        callStatusText(state: CallState.ending, direction: incoming),
        'Call ended',
      );
      expect(
        callStatusText(state: CallState.ending, direction: outgoing),
        'Call ended',
      );
    });

    test('error has no label because the screen renders its own error UI', () {
      expect(
        callStatusText(state: CallState.error, direction: incoming),
        isNull,
      );
      expect(
        callStatusText(state: CallState.error, direction: outgoing),
        isNull,
      );
    });
  });

  group('trackCallEnded', () {
    test('starts false and stays false in idle', () {
      expect(
        trackCallEnded(ended: false, state: CallState.idle),
        isFalse,
      );
    });

    test('latches as soon as the call starts ending', () {
      expect(
        trackCallEnded(ended: false, state: CallState.ending),
        isTrue,
      );
    });

    test('keeps the terminal label when ending becomes idle', () {
      expect(
        trackCallEnded(ended: true, state: CallState.idle),
        isTrue,
      );
    });

    test('preserves the latch while error is shown', () {
      expect(
        trackCallEnded(ended: true, state: CallState.error),
        isTrue,
      );
      expect(
        trackCallEnded(ended: false, state: CallState.error),
        isFalse,
      );
    });

    test('every live state clears the latch for a reused screen', () {
      const liveStates = [
        CallState.initializing,
        CallState.connecting,
        CallState.active,
        CallState.reconnecting,
      ];

      for (final state in liveStates) {
        expect(
          trackCallEnded(ended: true, state: state),
          isFalse,
          reason: '$state must clear the terminal latch',
        );
      }
    });

    test('follows a full terminal lifecycle', () {
      var ended = false;

      ended = trackCallEnded(ended: ended, state: CallState.initializing);
      expect(ended, isFalse);

      ended = trackCallEnded(ended: ended, state: CallState.ending);
      expect(ended, isTrue);

      ended = trackCallEnded(ended: ended, state: CallState.idle);
      expect(ended, isTrue);

      ended = trackCallEnded(ended: ended, state: CallState.initializing);
      expect(ended, isFalse);
    });
  });
}
