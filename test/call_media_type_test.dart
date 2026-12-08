import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallMediaType', () {
    test('keeps the persisted wire values stable', () {
      expect(CallMediaType.voice.wireValue, 'voice');
      expect(CallMediaType.video.wireValue, 'video');
    });

    test('parses video and falls back to voice for legacy or unknown values', () {
      expect(CallMediaType.fromWire('video'), CallMediaType.video);
      expect(CallMediaType.fromWire(' VIDEO '), CallMediaType.video);
      expect(CallMediaType.fromWire('voice'), CallMediaType.voice);
      expect(CallMediaType.fromWire(null), CallMediaType.voice);
      expect(CallMediaType.fromWire(''), CallMediaType.voice);
      expect(CallMediaType.fromWire('audio'), CallMediaType.voice);
    });

    test('isVideo only matches video', () {
      expect(CallMediaType.video.isVideo, isTrue);
      expect(CallMediaType.voice.isVideo, isFalse);
    });
  });
}
