import 'package:flutter_test/flutter_test.dart';
import 'package:chatme/core/utils/voice_waveform.dart';

void main() {
  group('normalizeDbfs', () {
    test('silence clamps to 0', () {
      expect(VoiceWaveform.normalizeDbfs(-160), 0);
      expect(VoiceWaveform.normalizeDbfs(-60), 0);
    });

    test('max loudness clamps to 1', () {
      expect(VoiceWaveform.normalizeDbfs(0), 1);
      expect(VoiceWaveform.normalizeDbfs(5), 1);
    });

    test('mid value is between 0 and 1', () {
      final v = VoiceWaveform.normalizeDbfs(-22.5);
      expect(v, closeTo(0.5, 0.001));
    });
  });

  group('encode/decode', () {
    test('round trips samples as 0..100 ints', () {
      final samples = [0.0, 0.5, 1.0, 0.23];
      final encoded = VoiceWaveform.encode(samples);
      expect(encoded, '0,50,100,23');
      final decoded = VoiceWaveform.decode(encoded);
      expect(decoded[0], closeTo(0.0, 0.001));
      expect(decoded[1], closeTo(0.5, 0.001));
      expect(decoded[2], closeTo(1.0, 0.001));
      expect(decoded[3], closeTo(0.23, 0.01));
    });

    test('empty and null decode to empty list', () {
      expect(VoiceWaveform.decode(null), isEmpty);
      expect(VoiceWaveform.decode(''), isEmpty);
      expect(VoiceWaveform.encode(const []), '');
    });

    test('bad parts are skipped', () {
      expect(VoiceWaveform.decode('10,foo,20'), [closeTo(0.1, 0.001), closeTo(0.2, 0.001)]);
    });
  });

  group('downsample', () {
    test('returns empty for empty input', () {
      expect(VoiceWaveform.downsample(const [], count: 10), isEmpty);
    });

    test('keeps values when already short', () {
      expect(VoiceWaveform.downsample([0.1, 0.2], count: 10), [closeTo(0.1, 0.001), closeTo(0.2, 0.001)]);
    });

    test('buckets by max and respects count', () {
      final out = VoiceWaveform.downsample([0.1, 0.9, 0.2, 0.3], count: 2);
      expect(out.length, 2);
      expect(out[0], closeTo(0.9, 0.001));
      expect(out[1], closeTo(0.3, 0.001));
    });
  });

  group('pseudo', () {
    test('is deterministic for same seed', () {
      final a = VoiceWaveform.pseudo('msg1', count: 24);
      final b = VoiceWaveform.pseudo('msg1', count: 24);
      expect(a, b);
    });

    test('differs for different seeds and stays in range', () {
      final a = VoiceWaveform.pseudo('a', count: 24);
      final b = VoiceWaveform.pseudo('b', count: 24);
      expect(a, isNot(equals(b)));
      expect(a.length, 24);
      expect(a.every((v) => v >= 0 && v <= 1), isTrue);
    });
  });
}
