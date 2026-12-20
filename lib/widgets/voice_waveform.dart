import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/utils/voice_waveform.dart';

const double _minShapeRange = 0.03;
const double _fullShapeRange = 0.5;
const double _displayFloor = 0.12;

/// Prepares stored samples for display only.
///
/// Keeps the original shape when it already uses enough height. A quiet or
/// saturated recording is stretched so its real ups and downs remain visible.
/// Completely flat data has no shape, so a stable pseudo shape is used instead.
List<double> _displaySamples(List<double> samples, String seed, int count) {
  if (samples.isEmpty || count <= 0) {
    return VoiceWaveform.pseudo(seed, count: count);
  }

  final clamped = samples.map((v) => v.clamp(0.0, 1.0).toDouble()).toList();
  var resampled = clamped.length == count
      ? clamped
      : VoiceWaveform.downsample(clamped, count: count);

  // downsample keeps short input as-is; fill the bar count by repeating real
  // values (no invented amplitudes) so a short note cannot overflow the row.
  if (resampled.isNotEmpty && resampled.length < count) {
    resampled = List<double>.generate(
      count,
      (i) => resampled[(i * resampled.length / count).floor()],
    );
  }
  if (resampled.isEmpty) return VoiceWaveform.pseudo(seed, count: count);

  var minV = 1.0;
  var maxV = 0.0;
  for (final v in resampled) {
    if (v < minV) minV = v;
    if (v > maxV) maxV = v;
  }
  final range = maxV - minV;
  if (range < _minShapeRange) return VoiceWaveform.pseudo(seed, count: count);
  if (range >= _fullShapeRange) return resampled;

  final scale = (1.0 - _displayFloor) / range;
  return resampled
      .map((v) => (_displayFloor + (v - minV) * scale).clamp(0.0, 1.0).toDouble())
      .toList();
}

Widget _waveBarBox(Color color, double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );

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
    final barCount = widget.barCount;
    final source = _displaySamples(widget.samples, widget.seed, barCount);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : barCount * 4.0;
        const gap = 2.0;
        final barWidth = math.max(2.0, (width - gap * (barCount - 1)) / barCount);
        final playedBars = widget.progress.clamp(0.0, 1.0) * barCount;

        Widget bars = SizedBox(
          height: widget.height,
          width: width,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List<Widget>.generate(barCount, (i) {
              final amp = source[i].clamp(0.05, 1.0);
              final barHeight = math.max(3.0, amp * widget.height);
              // Fractional progress inside this one bar: 0..1. The active
              // color is overpainted only over that part of the bar.
              final fill = (playedBars - i).clamp(0.0, 1.0).toDouble();
              return Padding(
                padding: EdgeInsets.only(right: i == barCount - 1 ? 0 : gap),
                child: Align(
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: barWidth,
                    height: barHeight,
                    child: Stack(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 90),
                          width: barWidth,
                          height: barHeight,
                          decoration: BoxDecoration(
                            color: widget.inactiveColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        if (fill > 0)
                          ClipRect(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: fill,
                              child: _waveBarBox(
                                widget.activeColor,
                                barWidth,
                                barHeight,
                              ),
                            ),
                          ),
                      ],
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

/// Live recording waveform. New samples slide in from the right at a constant
/// speed, so the bars glide instead of jumping one slot at a time.
class LiveVoiceWaveformBars extends StatefulWidget {
  final List<double> samples;
  final Color color;
  final double height;
  final int barCount;
  final Duration sampleInterval;

  const LiveVoiceWaveformBars({
    super.key,
    required this.samples,
    required this.color,
    this.height = 28,
    this.barCount = 30,
    this.sampleInterval = const Duration(milliseconds: 120),
  });

  @override
  State<LiveVoiceWaveformBars> createState() => _LiveVoiceWaveformBarsState();
}

class _LiveVoiceWaveformBarsState extends State<LiveVoiceWaveformBars>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _pending = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void didUpdateWidget(LiveVoiceWaveformBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    final added = widget.samples.length - oldWidget.samples.length;
    if (added < 0) {
      _pending = 0;
      _offset.value = 0;
      _ticker.stop();
    } else if (added > 0) {
      _pending = math.min(_pending + added, 2.0);
      _offset.value = _pending;
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    }
  }

  void _tick(Duration elapsed) {
    final step = (elapsed - _last).inMicroseconds /
        widget.sampleInterval.inMicroseconds;
    _last = elapsed;
    _pending = math.max(0.0, _pending - step);
    _offset.value = _pending;
    if (_pending == 0) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _LiveWavePainter(
            samples: widget.samples,
            color: widget.color,
            barCount: widget.barCount,
            offset: _offset,
          ),
        ),
      ),
    );
  }
}

class _LiveWavePainter extends CustomPainter {
  _LiveWavePainter({
    required this.samples,
    required this.color,
    required this.barCount,
    required this.offset,
  }) : super(repaint: offset);

  final List<double> samples;
  final Color color;
  final int barCount;
  final ValueNotifier<double> offset;

  static const double _gap = 2;
  static const double _minBar = 3;
  static const int _barAlpha = 70;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final slot = size.width / barCount;
    final barWidth = math.max(2.0, slot - _gap);
    final paint = Paint()..color = color.withAlpha(_barAlpha);
    final shift = offset.value;

    for (var age = 0; age <= barCount; age++) {
      final index = samples.length - 1 - age;
      if (index < 0) break;
      final centerX = (barCount - 0.5 - age + shift) * slot;
      if (centerX + barWidth / 2 <= 0 || centerX - barWidth / 2 >= size.width) {
        continue;
      }
      final barHeight = math.max(
        _minBar,
        samples[index].clamp(0.08, 1.0).toDouble() * size.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centerX, size.height / 2),
            width: barWidth,
            height: barHeight,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveWavePainter oldDelegate) =>
      oldDelegate.samples != samples ||
          oldDelegate.color != color ||
          oldDelegate.barCount != barCount;
}
