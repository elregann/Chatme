import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_constraints.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_video_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('media constraints', () {
    test('voice keeps the exact audio-only constraints used today', () {
      final constraints = callMediaConstraints(CallMediaType.voice);

      expect(constraints, CallConstants.audioConstraints);
      expect(constraints['video'], isFalse);
    });

    test('video defaults to the balanced 540p front camera', () {
      final constraints = callMediaConstraints(CallMediaType.video);
      final video = constraints['video'] as Map;

      expect(video['facingMode'], 'user');
      expect(video['width'], 960);
      expect(video['height'], 540);
      expect(video['frameRate'], 24);
      expect(constraints['audio'], CallConstants.audioConstraints['audio']);
    });

    test('a chosen quality reaches the native camera as plain numbers', () {
      final constraints = callMediaConstraints(
        CallMediaType.video,
        quality: CallVideoQuality.p360,
      );
      final video = constraints['video'] as Map;

      expect(video['width'], 640);
      expect(video['height'], 360);
      expect(video['frameRate'], 24);
    });

    test('the web camera uses browser-friendly ideal constraints', () {
      final constraints = callMediaConstraints(
        CallMediaType.video,
        web: true,
        quality: CallVideoQuality.p720,
      );
      final video = constraints['video'] as Map;

      expect(video['facingMode'], 'user');
      expect(video['width'], {'ideal': 1280});
      expect(video['height'], {'ideal': 720});
      expect(video['frameRate'], {'ideal': 30});
      expect(constraints['audio'], isA<Map>());
    });

    test('voice ignores the video quality setting', () {
      final constraints = callMediaConstraints(
        CallMediaType.voice,
        quality: CallVideoQuality.p1080,
      );

      expect(constraints, CallConstants.audioConstraints);
      expect(constraints['video'], isFalse);
    });
  });

  group('offer and answer options', () {
    test('voice never receives video', () {
      final options = callOfferOptions(CallMediaType.voice);

      expect(options['offerToReceiveAudio'], isTrue);
      expect(options['offerToReceiveVideo'], isFalse);
    });

    test('video receives audio and video', () {
      final options = callOfferOptions(CallMediaType.video);

      expect(options['offerToReceiveAudio'], isTrue);
      expect(options['offerToReceiveVideo'], isTrue);
    });
  });
}
