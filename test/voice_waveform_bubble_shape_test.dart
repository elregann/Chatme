import 'dart:math' as math;

import 'package:chatme/core/utils/voice_waveform.dart';
import 'package:chatme/widgets/voice_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _bubbleWaveform({
  required List<double> samples,
  double progress = 0,
  ValueChanged<double>? onSeek,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 230,
        child: VoiceWaveformBars(
          samples: samples,
          seed: 'stored-message',
          progress: progress,
          activeColor: Colors.blue,
          inactiveColor: Colors.blue.withAlpha(65),
          height: 34,
          barCount: 40,
          onSeek: onSeek,
        ),
      ),
    ),
  );
}

List<double> variedSamples() => VoiceWaveform.decode(
      VoiceWaveform.encode(
        List<double>.generate(48, (i) => 0.2 + (i % 5) * 0.15),
      ),
    );

void main() {
  test('flat stored samples are given a visible shape', () {
    final flat = VoiceWaveform.decode(
      VoiceWaveform.encode(List<double>.filled(48, 0.95)),
    );

    final shown = voiceWaveformDisplaySamples(flat, 'stored-message', 40);
    expect(shown.length, 40);
    final spread = shown.reduce((a, b) => math.max(a, b)) -
        shown.reduce((a, b) => math.min(a, b));
    expect(spread, greaterThan(0.03));
  });

  test('playback fills the current bar gradually instead of switching whole bars', () {
    const progress = 1.5 / 40;
    expect(voiceWaveformBarFill(progress, 0, 40), closeTo(1.0, 0.001));
    expect(voiceWaveformBarFill(progress, 1, 40), closeTo(0.5, 0.001));
    expect(voiceWaveformBarFill(progress, 2, 40), 0.0);
  });

  test('start and end have no partially filled bars', () {
    for (var i = 0; i < 40; i++) {
      expect(voiceWaveformBarFill(0, i, 40), 0.0);
      expect(voiceWaveformBarFill(1, i, 40), 1.0);
    }
  });

  testWidgets('bubble waveform uses one painter instead of 40 animated containers', (tester) async {
    await tester.pumpWidget(_bubbleWaveform(samples: variedSamples()));

    expect(
      find.descendant(
        of: find.byType(VoiceWaveformBars),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(find.byType(AnimatedContainer), findsNothing);
  });

  testWidgets('tapping the waveform still seeks to the tapped fraction', (tester) async {
    double? sought;
    await tester.pumpWidget(
      _bubbleWaveform(samples: variedSamples(), onSeek: (f) => sought = f),
    );

    await tester.tapAt(tester.getCenter(find.byType(VoiceWaveformBars)));
    expect(sought, closeTo(0.5, 0.03));
  });
}
