import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_media_constraints.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('media constraints', () {
    test('voice keeps the exact audio-only constraints used today', () {
      final constraints = callMediaConstraints(CallMediaType.voice);

      expect(constraints, CallConstants.audioConstraints);
      expect(constraints['video'], isFalse);
    });

    test('video adds a front camera but keeps the voice audio settings', () {
      final constraints = callMediaConstraints(CallMediaType.video);
      final video = constraints['video'] as Map;

      expect(video['facingMode'], 'user');
      expect(constraints['audio'], CallConstants.audioConstraints['audio']);
    });

    test('the web camera uses browser-friendly constraints', () {
      final constraints =
          callMediaConstraints(CallMediaType.video, web: true);
      final video = constraints['video'] as Map;

      expect(video['facingMode'], 'user');
      expect(constraints['audio'], isA<Map>());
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
