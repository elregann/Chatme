import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_pip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isVideoCallPipLive', () {
    test('answered video call states are live', () {
      for (final state in [
        CallState.connecting,
        CallState.active,
        CallState.reconnecting,
      ]) {
        expect(
          isVideoCallPipLive(
            state: state,
            isVideoCall: true,
            callEnded: false,
            hasError: false,
          ),
          isTrue,
          reason: '$state',
        );
      }
    });

    test('ringing, idle and teardown states are not live', () {
      for (final state in [
        CallState.idle,
        CallState.initializing,
        CallState.ringing,
        CallState.ending,
        CallState.error,
      ]) {
        expect(
          isVideoCallPipLive(
            state: state,
            isVideoCall: true,
            callEnded: false,
            hasError: false,
          ),
          isFalse,
          reason: '$state',
        );
      }
    });

    test('voice calls never use the video PiP overlay', () {
      expect(
        isVideoCallPipLive(
          state: CallState.active,
          isVideoCall: false,
          callEnded: false,
          hasError: false,
        ),
        isFalse,
      );
    });

    test('an ended or errored call is not live', () {
      expect(
        isVideoCallPipLive(
          state: CallState.active,
          isVideoCall: true,
          callEnded: true,
          hasError: false,
        ),
        isFalse,
      );
      expect(
        isVideoCallPipLive(
          state: CallState.active,
          isVideoCall: true,
          callEnded: false,
          hasError: true,
        ),
        isFalse,
      );
    });
  });

  group('shouldShowSystemPipVideo', () {
    test('shows video in system PiP when a live call has no open screen', () {
      expect(
        shouldShowSystemPipVideo(
          inPictureInPicture: true,
          state: CallState.active,
          isVideoCall: true,
          callEnded: false,
          hasError: false,
          callScreenOpen: false,
        ),
        isTrue,
      );
    });

    test('does not draw over the call screen compact layout', () {
      expect(
        shouldShowSystemPipVideo(
          inPictureInPicture: true,
          state: CallState.active,
          isVideoCall: true,
          callEnded: false,
          hasError: false,
          callScreenOpen: true,
        ),
        isFalse,
      );
    });

    test('does not show outside system PiP', () {
      expect(
        shouldShowSystemPipVideo(
          inPictureInPicture: false,
          state: CallState.active,
          isVideoCall: true,
          callEnded: false,
          hasError: false,
          callScreenOpen: false,
        ),
        isFalse,
      );
    });
  });

  group('shouldOpenCallPipWindow', () {
    bool open({
      bool isAndroid = true,
      bool inPip = false,
      CallState state = CallState.active,
      bool video = true,
      bool ended = false,
      bool error = false,
    }) =>
        shouldOpenCallPipWindow(
          isAndroid: isAndroid,
          inPictureInPicture: inPip,
          state: state,
          isVideoCall: video,
          callEnded: ended,
          hasError: error,
        );

    test('opens for a live video call on Android', () {
      expect(open(), isTrue);
      expect(open(state: CallState.connecting), isTrue);
      expect(open(state: CallState.reconnecting), isTrue);
    });

    test('does not open off Android or while already in PiP', () {
      expect(open(isAndroid: false), isFalse);
      expect(open(inPip: true), isFalse);
    });

    test('does not open for voice, ended or failed calls', () {
      expect(open(video: false), isFalse);
      expect(open(ended: true), isFalse);
      expect(open(error: true), isFalse);
      expect(open(state: CallState.ending), isFalse);
    });
  });

  group('pickCallPipTrackId', () {
    test('prefers the id seen by onTrack', () {
      expect(
        pickCallPipTrackId(tracked: 'a', streamTrackIds: ['b']),
        'a',
      );
    });

    test('falls back to the stream track list', () {
      expect(
        pickCallPipTrackId(tracked: null, streamTrackIds: ['', 'b']),
        'b',
      );
      expect(
        pickCallPipTrackId(tracked: '', streamTrackIds: ['b']),
        'b',
      );
    });

    test('is null when no id is known', () {
      expect(pickCallPipTrackId(tracked: null, streamTrackIds: []), isNull);
    });
  });

  group('callPipWindowPayload', () {
    test('keeps the camera on only when a track id exists', () {
      expect(
        callPipWindowPayload(trackId: 't1', name: 'Alice', cameraOn: true),
        {'trackId': 't1', 'name': 'Alice', 'cameraOn': true},
      );
      expect(
        callPipWindowPayload(trackId: null, name: 'Alice', cameraOn: true),
        {'trackId': '', 'name': 'Alice', 'cameraOn': false},
      );
      expect(
        callPipWindowPayload(trackId: 't1', name: 'Alice', cameraOn: false),
        {'trackId': 't1', 'name': 'Alice', 'cameraOn': false},
      );
    });
  });

  group('useCallPipLayout', () {
    test('compact layout is used only inside system PiP for a live call', () {
      expect(
        useCallPipLayout(inPictureInPicture: true, callEnded: false),
        isTrue,
      );
      expect(
        useCallPipLayout(inPictureInPicture: true, callEnded: true),
        isFalse,
      );
      expect(
        useCallPipLayout(inPictureInPicture: false, callEnded: false),
        isFalse,
      );
    });
  });
}
