import 'dart:math' as math;

/// Voice-note waveform helpers.
///
/// Samples are normalized amplitudes in the 0..1 range. For transport/storage
/// they are encoded as comma-separated integers 0..100.
class VoiceWaveform {
  static const int defaultSampleCount = 48;
  static const double _silenceDbfs = -45;
  static const double _maxDbfs = 0;

  /// Maps a dBFS value (typically around -160..0) to 0..1.
  static double normalizeDbfs(double dbfs) {
    if (dbfs.isNaN || dbfs.isInfinite) return 0;
    final clamped = dbfs.clamp(_silenceDbfs, _maxDbfs).toDouble();
    return (clamped - _silenceDbfs) / (_maxDbfs - _silenceDbfs);
  }

  /// Reduces [samples] to [count] buckets by taking the max in each bucket.
  /// Returns an empty list for empty input.
  static List<double> downsample(List<double> samples, {int count = defaultSampleCount}) {
    if (samples.isEmpty || count <= 0) return const [];
    if (samples.length <= count) {
      return samples.map((v) => v.clamp(0.0, 1.0).toDouble()).toList();
    }
    final out = <double>[];
    for (var i = 0; i < count; i++) {
      final start = (i * samples.length / count).floor();
      final end = (((i + 1) * samples.length / count).floor()).clamp(start + 1, samples.length);
      var maxV = 0.0;
      for (var j = start; j < end; j++) {
        final v = samples[j].clamp(0.0, 1.0).toDouble();
        if (v > maxV) maxV = v;
      }
      out.add(maxV);
    }
    return out;
  }

  /// Encodes normalized samples (0..1) as comma-separated integers 0..100.
  static String encode(List<double> samples) {
    if (samples.isEmpty) return '';
    return samples
        .map((v) => (v.clamp(0.0, 1.0) * 100).round().clamp(0, 100).toString())
        .join(',');
  }

  /// Decodes a waveform string from [encode]. Returns empty list on bad input.
  static List<double> decode(String? value, {int maxSamples = 120}) {
    if (value == null || value.trim().isEmpty) return const [];
    final parts = value.split(',');
    final out = <double>[];
    for (final part in parts) {
      if (out.length >= maxSamples) break;
      final n = int.tryParse(part.trim());
      if (n == null) continue;
      out.add((n.clamp(0, 100)) / 100.0);
    }
    return out;
  }

  /// Deterministic pseudo waveform for messages that do not carry real samples
  /// (older messages / other clients). Stable for the same [seed].
  static List<double> pseudo(String seed, {int count = defaultSampleCount}) {
    var hash = 2166136261;
    for (final code in seed.codeUnits) {
      hash ^= code;
      hash = (hash * 16777619) & 0x7fffffff;
    }
    final rnd = math.Random(hash);
    return List<double>.generate(count, (i) {
      final mid = (count - 1) / 2;
      final envelope = mid == 0 ? 1.0 : 0.45 + 0.55 * (1 - ((i - mid).abs() / mid));
      return (0.15 + rnd.nextDouble() * 0.75) * envelope;
    });
  }
}
