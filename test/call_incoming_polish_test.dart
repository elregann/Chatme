import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_signal_media.dart';
import 'package:chatme/core/utils/call_status_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('incoming video label', () {
    test('a ringing incoming video call says video', () {
      for (final state in [
        CallState.idle,
        CallState.initializing,
        CallState.ringing,
      ]) {
        expect(
          callStatusText(
            state: state,
            direction: CallType.incoming,
            mediaType: CallMediaType.video,
          ),
          'Incoming Video Call',
        );
      }
    });

    test('voice and the default keep the old label', () {
      expect(
        callStatusText(state: CallState.idle, direction: CallType.incoming),
        'Incoming Call',
      );
      expect(incomingCallLabel(CallMediaType.voice), 'Incoming Call');
    });

    test('outgoing and live labels ignore the media type', () {
      expect(
        callStatusText(
          state: CallState.idle,
          direction: CallType.outgoing,
          mediaType: CallMediaType.video,
        ),
        'Calling',
      );
      expect(
        callStatusText(
          state: CallState.connecting,
          direction: CallType.incoming,
          mediaType: CallMediaType.video,
        ),
        'Connecting',
      );
    });
  });

  group('incomingActionsPending', () {
    bool pending({
      bool isIncoming = true,
      bool accepted = false,
      CallState state = CallState.idle,
      bool ended = false,
    }) =>
        incomingActionsPending(
          isIncoming: isIncoming,
          acceptedByMe: accepted,
          state: state,
          callEnded: ended,
        );

    test('true while the call is ringing and not answered', () {
      expect(pending(), isTrue);
    });

    test('stays true through ending and the idle teardown after it', () {
      expect(pending(state: CallState.ending, ended: true), isTrue);
      expect(pending(state: CallState.idle, ended: true), isTrue);
    });

    test('false for outgoing calls and answered calls', () {
      expect(pending(isIncoming: false), isFalse);
      expect(pending(accepted: true), isFalse);
      expect(pending(accepted: true, state: CallState.ending, ended: true),
          isFalse);
    });

    test('false for a reopened screen of a call that is already live', () {
      expect(pending(state: CallState.active), isFalse);
    });
  });

  group('hangupSignal', () {
    test('carries the media type', () {
      final video = hangupSignal(CallMediaType.video);
      expect(video['type'], 'hangup');
      expect(callMediaTypeFromSignal(video), CallMediaType.video);
    });

    test('voice stays voice', () {
      expect(
        callMediaTypeFromSignal(hangupSignal(CallMediaType.voice)),
        CallMediaType.voice,
      );
    });

    test('an old hangup without the field is voice', () {
      expect(callMediaTypeFromSignal({'type': 'hangup'}), CallMediaType.voice);
    });
  });

  group('userEndCallSignal', () {
    test('a video call sends a video hangup', () {
      final signal = userEndCallSignal(CallMediaType.video, isTimeout: false);

      expect(signal, isNotNull);
      expect(signal!['type'], 'hangup');
      expect(callMediaTypeFromSignal(signal), CallMediaType.video);
    });

    test('voice stays voice', () {
      final signal = userEndCallSignal(CallMediaType.voice, isTimeout: false);

      expect(callMediaTypeFromSignal(signal!), CallMediaType.voice);
    });

    test('a timeout sends nothing, the manager owns that hangup', () {
      expect(
        userEndCallSignal(CallMediaType.video, isTimeout: true),
        isNull,
      );
    });
  });
}
