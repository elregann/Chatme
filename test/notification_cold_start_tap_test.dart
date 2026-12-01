import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'notification tap listener is registered before NotificationHandler.init',
    () {
      final source = File('lib/main.dart').readAsStringSync();
      final listenerIndex = source.indexOf(
        'NotificationHandler.onNotificationClick.stream.listen',
      );
      final initIndex = source.indexOf(
        'NotificationHandler.init(relayManager: _relayManager)',
      );

      expect(listenerIndex, isNonNegative,
          reason: 'notification tap listener was not found');
      expect(initIndex, isNonNegative,
          reason: 'NotificationHandler.init call was not found');
      expect(
        listenerIndex,
        lessThan(initIndex),
        reason: 'A cold-start notification tap emitted during init is lost '
            'when the tap listener is registered after init.',
      );
    },
  );
}
