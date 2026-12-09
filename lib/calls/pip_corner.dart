import 'dart:math' as math;
import 'dart:ui';

/// The four resting places of the small self-view tile.
///
/// The snapping rule follows Element iOS `PiPView.swift`: where the tile's
/// centre lands on release picks the side, with no fling velocity and no
/// distance threshold. See `docs/calls/self-view.md`.
enum PipCorner { topLeft, topRight, bottomLeft, bottomRight }

/// The area the small tile may move in.
///
/// [top] and [bottom] keep it clear of the call header and the control bar,
/// [margin] is the gap to the left and right edges.
class PipBounds {
  const PipBounds({
    required this.area,
    required this.pip,
    required this.margin,
    required this.top,
    required this.bottom,
  });

  final Size area;
  final Size pip;
  final double margin;
  final double top;
  final double bottom;

  double get minX => margin;
  double get maxX => math.max(minX, area.width - pip.width - margin);
  double get minY => top;
  double get maxY => math.max(minY, area.height - pip.height - bottom);
}

/// Top left point of the tile when it rests in [corner].
Offset pipCornerOrigin(PipCorner corner, PipBounds bounds) {
  final left = corner == PipCorner.topLeft || corner == PipCorner.bottomLeft;
  final up = corner == PipCorner.topLeft || corner == PipCorner.topRight;
  return Offset(
    left ? bounds.minX : bounds.maxX,
    up ? bounds.minY : bounds.maxY,
  );
}

/// Keeps a dragged tile inside [bounds].
Offset clampPipOrigin(Offset origin, PipBounds bounds) {
  return Offset(
    origin.dx.clamp(bounds.minX, bounds.maxX).toDouble(),
    origin.dy.clamp(bounds.minY, bounds.maxY).toDouble(),
  );
}

/// The corner a released tile settles in: the side of the screen its centre is
/// on, and the half of the movable height its top edge is in.
PipCorner nearestPipCorner(Offset origin, PipBounds bounds) {
  final centreX = origin.dx + bounds.pip.width / 2;
  final left = centreX < bounds.area.width / 2;
  final up = origin.dy < (bounds.minY + bounds.maxY) / 2;
  if (up) return left ? PipCorner.topLeft : PipCorner.topRight;
  return left ? PipCorner.bottomLeft : PipCorner.bottomRight;
}
