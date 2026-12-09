import 'dart:ui';

import 'package:chatme/calls/pip_corner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bounds = PipBounds(
    area: Size(400, 800),
    pip: Size(90, 160),
    margin: 12,
    top: 100,
    bottom: 96,
  );

  group('pipCornerOrigin', () {
    test('places each corner inside the margins', () {
      expect(pipCornerOrigin(PipCorner.topLeft, bounds), const Offset(12, 100));
      expect(pipCornerOrigin(PipCorner.topRight, bounds), const Offset(298, 100));
      expect(
        pipCornerOrigin(PipCorner.bottomLeft, bounds),
        const Offset(12, 544),
      );
      expect(
        pipCornerOrigin(PipCorner.bottomRight, bounds),
        const Offset(298, 544),
      );
    });

    test('a tiny area never gives a reversed range', () {
      const tiny = PipBounds(
        area: Size(80, 200),
        pip: Size(90, 160),
        margin: 12,
        top: 100,
        bottom: 96,
      );

      expect(pipCornerOrigin(PipCorner.bottomRight, tiny), const Offset(12, 100));
    });
  });

  group('clampPipOrigin', () {
    test('keeps a tile that was dragged out of the area inside it', () {
      expect(clampPipOrigin(const Offset(-50, -50), bounds), const Offset(12, 100));
      expect(clampPipOrigin(const Offset(900, 900), bounds), const Offset(298, 544));
    });

    test('leaves a tile that is already inside untouched', () {
      expect(clampPipOrigin(const Offset(150, 300), bounds), const Offset(150, 300));
    });
  });

  group('nearestPipCorner', () {
    test('settles by the side of the centre and the half of the height', () {
      expect(nearestPipCorner(const Offset(20, 120), bounds), PipCorner.topLeft);
      expect(nearestPipCorner(const Offset(290, 120), bounds), PipCorner.topRight);
      expect(nearestPipCorner(const Offset(20, 500), bounds), PipCorner.bottomLeft);
      expect(
        nearestPipCorner(const Offset(290, 500), bounds),
        PipCorner.bottomRight,
      );
    });

    test('the middle of the screen goes to the right', () {
      expect(nearestPipCorner(const Offset(155, 120), bounds), PipCorner.topRight);
    });

    test('a tile whose centre crossed the middle changes side', () {
      expect(nearestPipCorner(const Offset(154, 120), bounds), PipCorner.topLeft);
    });

    test('every corner origin maps back to its own corner', () {
      for (final corner in PipCorner.values) {
        expect(
          nearestPipCorner(pipCornerOrigin(corner, bounds), bounds),
          corner,
        );
      }
    });
  });
}
