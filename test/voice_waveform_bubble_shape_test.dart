import 'dart:math' as math;

import 'package:chatme/core/utils/voice_waveform.dart';
import 'package:chatme/widgets/voice_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _bubbleWaveform(List<double> samples) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 230,
        child: VoiceWaveformBars(
          samples: samples,
          seed: 'stored-message',
          progress: 0,
          activeColor: Colors.blue,
          inactiveColor: Colors.blue.withAlpha(65),
          height: 34,
          barCount: 40,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('flat stored waveform must not render as one solid rectangle', (tester) async {
    // Simulates VoiceRecorder.finish() when mic amplitude saturates (loud voice
    // or mic too close): nearly every normalized sample lands at ~0.95.
    final encoded = VoiceWaveform.encode(List<double>.filled(48, 0.95));
    final samples = VoiceWaveform.decode(encoded);

    await tester.pumpWidget(_bubbleWaveform(samples));
    await tester.pumpAndSettle();

    // AnimatedContainer builds an inner Container whose tight constraints hold
    // the rendered height (Container has no public `height` getter here).
    final heights = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(VoiceWaveformBars),
            matching: find.byType(Container),
          ),
        )
        .where((w) =>
            w.constraints != null &&
            w.constraints!.hasTightHeight &&
            w.constraints!.maxHeight > 0)
        .map((w) => w.constraints!.maxHeight)
        .toList();

    expect(heights.length, 40);
    final spread = heights.reduce((a, b) => math.max(a, b)) -
        heights.reduce((a, b) => math.min(a, b));
    expect(
      spread,
      greaterThan(3.0),
      reason: 'All bars are equally tall, so the bubble is a full rectangle '
          'instead of a waveform (encoded=$encoded)',
    );
  });
}
