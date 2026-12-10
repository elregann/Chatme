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
