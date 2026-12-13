import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_signal_media.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('media type carried by a call signal', () {
    test('reads the mediaType field', () {
      expect(
        callMediaTypeFromSignal({'type': 'offer', 'mediaType': 'video'}),
        CallMediaType.video,
      );
      expect(
        callMediaTypeFromSignal({'type': 'hangup', 'mediaType': 'voice'}),
        CallMediaType.voice,
      );
    });

    test('accepts the legacy snake_case key and mixed case', () {
      expect(
        callMediaTypeFromSignal({'media_type': ' VIDEO '}),
        CallMediaType.video,
      );
    });

    test('missing or malformed signals always fall back to voice', () {
      expect(callMediaTypeFromSignal(null), CallMediaType.voice);
      expect(callMediaTypeFromSignal({'type': 'offer'}), CallMediaType.voice);
      expect(callMediaTypeFromSignal({'mediaType': 42}), CallMediaType.voice);
      expect(callMediaTypeFromSignal('video'), CallMediaType.voice);
    });

    test('camera state is only read when it is a boolean', () {
      expect(cameraEnabledFromSignal({'cameraOn': false}), isFalse);
      expect(cameraEnabledFromSignal({'enabled': true}), isTrue);
      expect(cameraEnabledFromSignal({'cameraOn': 'false'}), isNull);
      expect(cameraEnabledFromSignal(null), isNull);
    });
  });
}
