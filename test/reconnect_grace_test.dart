// reconnect_grace_test.dart

import 'package:chatme/core/utils/reconnect_grace.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReconnectGrace', () {
    test('fires exactly once after the grace duration', () {
      fakeAsync((async) {
        var fired = 0;
        final grace = ReconnectGrace(
          duration: const Duration(seconds: 4),
          onElapsed: () => fired++,
        );

        expect(grace.start(), isTrue);
        expect(grace.isPending, isTrue);

        async.elapse(const Duration(milliseconds: 3999));
        expect(fired, 0);
        expect(grace.isPending, isTrue);

        async.elapse(const Duration(milliseconds: 1));
        expect(fired, 1);
        expect(grace.isPending, isFalse);

        async.elapse(const Duration(seconds: 30));
        expect(fired, 1);
      });
    });

    test('is idempotent while a window is pending', () {
      fakeAsync((async) {
        var fired = 0;
        final grace = ReconnectGrace(
          duration: const Duration(seconds: 4),
          onElapsed: () => fired++,
        );

        expect(grace.start(), isTrue);
        expect(grace.start(), isFalse);
        expect(grace.start(), isFalse);

        async.elapse(const Duration(seconds: 4));
        expect(fired, 1);
        expect(grace.isPending, isFalse);
      });
    });

    test('cancel prevents the callback', () {
      fakeAsync((async) {
        var fired = 0;
        final grace = ReconnectGrace(
          duration: const Duration(seconds: 4),
          onElapsed: () => fired++,
        );

        expect(grace.start(), isTrue);
        grace.cancel();
        expect(grace.isPending, isFalse);

        async.elapse(const Duration(seconds: 30));
        expect(fired, 0);
      });
    });

    test('cancel after firing is safe', () {
      fakeAsync((async) {
        var fired = 0;
        final grace = ReconnectGrace(
          duration: const Duration(seconds: 4),
          onElapsed: () => fired++,
        );

        grace.start();
        async.elapse(const Duration(seconds: 4));
        expect(fired, 1);

        grace.cancel();
        async.elapse(const Duration(seconds: 30));
        expect(fired, 1);
      });
    });

    test('can be restarted after it fired', () {
      fakeAsync((async) {
        var fired = 0;
        final grace = ReconnectGrace(
          duration: const Duration(seconds: 4),
          onElapsed: () => fired++,
        );

        expect(grace.start(), isTrue);
        async.elapse(const Duration(seconds: 4));
        expect(fired, 1);

        expect(grace.start(), isTrue);
        async.elapse(const Duration(seconds: 4));
        expect(fired, 2);
      });
    });
  });
}
