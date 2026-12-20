import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/utils/voice_waveform.dart';

/// Renders a voice-note waveform as vertical bars.
///
/// When [samples] is empty, [seed] is used to generate a deterministic pseudo
/// waveform so older messages still show a waveform shape.
class VoiceWaveformBars extends StatefulWidget {
  final List<double> samples;
  final String seed;
  final double progress; // 0..1
  final Color activeColor;
  final Color inactiveColor;
  final double height;
  final int barCount;
  final ValueChanged<double>? onScrub;
  final ValueChanged<double>? onSeek;

  const VoiceWaveformBars({
    super.key,
    required this.samples,
    required this.seed,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    this.height = 34,
    this.barCount = 40,
    this.onScrub,
    this.onSeek,
  });

  @override
  State<VoiceWaveformBars> createState() => _VoiceWaveformBarsState();
}

class _VoiceWaveformBarsState extends State<VoiceWaveformBars> {
  double? _lastFraction;

  @override
  Widget build(BuildContext context) {
    final samples = widget.samples;
    final barCount = widget.barCount;
    final source = samples.isNotEmpty
        ? (samples.length == barCount
            ? samples
            : VoiceWaveform.downsample(samples, count: barCount))
        : VoiceWaveform.pseudo(widget.seed, count: barCount);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : barCount * 4.0;
        const gap = 2.0;
        final barWidth = math.max(2.0, (width - gap * (barCount - 1)) / barCount);
        final activeBars = (widget.progress.clamp(0.0, 1.0) * barCount).round();

        Widget bars = SizedBox(
          height: widget.height,
          width: width,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List<Widget>.generate(barCount, (i) {
              final amp = source[i].clamp(0.05, 1.0);
              final barHeight = math.max(3.0, amp * widget.height);
              final color = i < activeBars ? widget.activeColor : widget.inactiveColor;
              return Padding(
                padding: EdgeInsets.only(right: i == barCount - 1 ? 0 : gap),
                child: Align(
                  alignment: Alignment.center,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 90),
                    width: barWidth,
                    height: barHeight,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              );
            }),
          ),
        );

        if (widget.onSeek == null && widget.onScrub == null) return bars;
        double fraction(Offset pos) => (pos.dx / width).clamp(0.0, 1.0);
        void scrub(double f) {
          _lastFraction = f;
          widget.onScrub?.call(f);
        }
        void commit([double? f]) {
          final value = f ?? _lastFraction;
          _lastFraction = null;
          if (value != null) widget.onSeek?.call(value);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => scrub(fraction(d.localPosition)),
          onTapUp: (d) => commit(fraction(d.localPosition)),
          onHorizontalDragStart: (d) => scrub(fraction(d.localPosition)),
          onHorizontalDragUpdate: (d) => scrub(fraction(d.localPosition)),
          onHorizontalDragEnd: (_) => commit(),
          onHorizontalDragCancel: () {
            _lastFraction = null;
            widget.onScrub?.call(widget.progress);
          },
          child: bars,
        );
      },
    );
  }
}

/// Live recording waveform that animates as new samples arrive.
class LiveVoiceWaveformBars extends StatelessWidget {
  final List<double> samples;
  final Color color;
  final double height;
  final int barCount;

  const LiveVoiceWaveformBars({
    super.key,
    required this.samples,
    required this.color,
    this.height = 28,
    this.barCount = 30,
  });

  @override
  Widget build(BuildContext context) {
    final tail = samples.length > barCount
        ? samples.sublist(samples.length - barCount)
        : samples;
    final padded = List<double>.filled(barCount, 0.08);
    final offset = barCount - tail.length;
    for (var i = 0; i < tail.length; i++) {
      padded[offset + i] = tail[i].clamp(0.08, 1.0);
    }

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
          ? constraints.maxWidth
          : barCount * 4.0;
      const gap = 2.0;
      final barWidth = math.max(2.0, (width - gap * (barCount - 1)) / barCount);
      return SizedBox(
        height: height,
        width: width,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List<Widget>.generate(barCount, (i) {
            final filled = i >= offset;
            final barHeight = math.max(3.0, padded[i] * height);
            return Padding(
              padding: EdgeInsets.only(right: i == barCount - 1 ? 0 : gap),
              child: Align(
                alignment: Alignment.center,
                child: filled
                    ? AnimatedContainer(
                        duration: const Duration(milliseconds: 80),
                        width: barWidth,
                        height: barHeight,
                        decoration: BoxDecoration(
                          color: color.withAlpha(70),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      )
                    : SizedBox(width: barWidth),
              ),
            );
          }),
        ),
      );
    });
  }
}
