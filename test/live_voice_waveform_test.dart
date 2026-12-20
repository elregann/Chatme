import 'package:chatme/widgets/voice_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(List<double> samples, {double width = 200}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: LiveVoiceWaveformBars(
            samples: samples,
            color: Colors.cyan,
            height: 28,
          ),
        ),
      ),
    ),
  );

  testWidgets('it fills the given width and keeps its height', (tester) async {
    await tester.pumpWidget(host(List.filled(10, 0.5)));

    expect(
      tester.getSize(find.byType(LiveVoiceWaveformBars)),
      const Size(200, 28),
    );
  });

  testWidgets('a narrow box never overflows', (tester) async {
    await tester.pumpWidget(host(List.filled(40, 0.6), width: 60));

    expect(tester.takeException(), isNull);
  });

  testWidgets('it glides after a new sample and then stops repainting',
          (tester) async {
        await tester.pumpWidget(host(List.filled(10, 0.5)));
        await tester.pumpWidget(host(List.filled(11, 0.5)));

        await tester.pumpAndSettle();

        expect(tester.binding.hasScheduledFrame, isFalse);
      });

  testWidgets('starting a new recording resets the glide', (tester) async {
    await tester.pumpWidget(host(List.filled(10, 0.5)));
    await tester.pumpWidget(host(List.filled(11, 0.5)));
    await tester.pumpWidget(host(const <double>[]));

    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
