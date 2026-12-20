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
List<double> voiceWaveformDisplaySamples(List<double> samples, String seed, int count) {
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

/// How much of bar [index] is painted with the active color (0..1).
///
/// Progress is continuous: bar 0 fills 0→100%, then bar 1 starts at 1%, and
/// so on. Pure math so it can be verified without rendering a widget.
double voiceWaveformBarFill(double progress, int index, int barCount) {
  if (barCount <= 0) return 0;
  final played = progress.clamp(0.0, 1.0) * barCount;
  return (played - index).clamp(0.0, 1.0).toDouble();
}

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

  List<double>? _cachedSamples;
  String? _cachedSeed;
  int? _cachedCount;
  List<double>? _shown;

  List<double> _shownSamples() {
    final samples = widget.samples;
    if (_shown == null ||
        _cachedSamples != samples ||
        _cachedSeed != widget.seed ||
        _cachedCount != widget.barCount) {
      _shown = voiceWaveformDisplaySamples(samples, widget.seed, widget.barCount);
      _cachedSamples = samples;
      _cachedSeed = widget.seed;
      _cachedCount = widget.barCount;
    }
    return _shown!;
  }

  @override
  Widget build(BuildContext context) {
    final barCount = widget.barCount;
    final source = _shownSamples();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : barCount * 4.0;

        Widget bars = SizedBox(
          height: widget.height,
          width: width,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _BubbleWavePainter(
                samples: source,
                progress: widget.progress,
                activeColor: widget.activeColor,
                inactiveColor: widget.inactiveColor,
                barCount: barCount,
                height: widget.height,
              ),
              size: Size(width, widget.height),
            ),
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

/// One painter for the whole bubble waveform: 40 bars are drawn directly on
/// canvas instead of creating 40 animated widget trees on every progress tick.
class _BubbleWavePainter extends CustomPainter {
  _BubbleWavePainter({
    required this.samples,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.barCount,
    required this.height,
  });

  final List<double> samples;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final int barCount;
  final double height;

  static const double _gap = 2;
  static const double _minBar = 3;
  static const Radius _radius = Radius.circular(2);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final barWidth = math.max(2.0, (size.width - _gap * (barCount - 1)) / barCount);
    final inactive = Paint()..color = inactiveColor;
    final active = Paint()..color = activeColor;

    for (var i = 0; i < barCount && i < samples.length; i++) {
      final barHeight = math.max(
        _minBar,
        samples[i].clamp(0.05, 1.0).toDouble() * height,
      );
      final rect = Rect.fromCenter(
        center: Offset(
          i * (barWidth + _gap) + barWidth / 2,
          size.height / 2,
        ),
        width: barWidth,
        height: barHeight,
      );
      final bar = RRect.fromRectAndRadius(rect, _radius);
      canvas.drawRRect(bar, inactive);

      final fill = voiceWaveformBarFill(progress, i, barCount);
      if (fill <= 0) continue;
      canvas.save();
      canvas.clipRRect(bar);
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left,
          rect.top,
          rect.width * fill,
          rect.height,
        ),
        active,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BubbleWavePainter old) =>
      old.samples != samples ||
      old.progress != progress ||
      old.activeColor != activeColor ||
      old.inactiveColor != inactiveColor ||
      old.barCount != barCount ||
      old.height != height;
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
