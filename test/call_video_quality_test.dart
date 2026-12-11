import 'package:chatme/calls/call_video_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallVideoQuality', () {
    test('every stored id resolves back to the same quality', () {
      for (final quality in CallVideoQuality.values) {
        expect(CallVideoQuality.fromId(quality.id), quality);
      }
    });

    test('missing or unknown stored values fall back to auto', () {
      expect(CallVideoQuality.fromId(null), CallVideoQuality.auto);
      expect(CallVideoQuality.fromId(''), CallVideoQuality.auto);
      expect(CallVideoQuality.fromId('4k'), CallVideoQuality.auto);
    });

    test('auto is the balanced 540p profile', () {
      const auto = CallVideoQuality.auto;

      expect(auto.width, 960);
      expect(auto.height, 540);
      expect(auto.frameRate, 24);
      expect(auto.summary, 'Auto · 540p');
    });

    test('360p is the smallest option and 1080p the largest', () {
      expect(CallVideoQuality.p360.width, 640);
      expect(CallVideoQuality.p360.height, 360);
      expect(CallVideoQuality.p1080.width, 1920);
      expect(CallVideoQuality.p1080.height, 1080);
    });
  });
}
