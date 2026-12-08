import 'package:chatme/calls/call_bubble_payload.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallBubblePayload', () {
    test('parses a voice call bubble', () {
      final payload =
          CallBubblePayload.tryParse('[CALL]:incoming:voice:duration:12');

      expect(payload, isNotNull);
      expect(payload!.direction, 'incoming');
      expect(payload.mediaType, CallMediaType.voice);
      expect(payload.durationSeconds, 12);
      expect(payload.isIncoming, isTrue);
      expect(payload.isMissed, isFalse);
    });

    test('parses a missed video call bubble', () {
      final payload =
          CallBubblePayload.tryParse('[CALL]:missed:video:duration:0');

      expect(payload, isNotNull);
      expect(payload!.direction, 'missed');
      expect(payload.mediaType, CallMediaType.video);
      expect(payload.durationSeconds, 0);
      expect(payload.isMissed, isTrue);
    });

    test('encodes back to the persisted format', () {
      const payload = CallBubblePayload(
        direction: 'outgoing',
        mediaType: CallMediaType.video,
        durationSeconds: 75,
      );

      expect(payload.encode(), '[CALL]:outgoing:video:duration:75');
    });

    test('falls back to voice and zero duration for legacy rows', () {
      final payload = CallBubblePayload.tryParse('[CALL]:outgoing:duration:5');

      expect(payload, isNotNull);
      expect(payload!.mediaType, CallMediaType.voice);
      expect(payload.durationSeconds, 0);
    });

    test('ignores non-call text', () {
      expect(CallBubblePayload.tryParse('hello'), isNull);
      expect(CallBubblePayload.looksLikeCall('[CALL]:'), isTrue);
      expect(CallBubblePayload.looksLikeCall('hello'), isFalse);
    });
  });
}
