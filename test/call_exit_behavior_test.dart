import 'dart:io';

import 'package:chatme/core/utils/call_status_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('callExitAction', () {
    test('a call opened from a notification backgrounds the task', () {
      expect(
        callExitAction(closeAppWhenCallEnds: true, endedOnScreen: true),
        CallExitAction.moveTaskToBack,
      );
    });

    test('an ordinary call screen leaves the app alone', () {
      expect(
        callExitAction(closeAppWhenCallEnds: false, endedOnScreen: true),
        CallExitAction.none,
      );
    });

    test('a minimized notification call does not background the app', () {
      expect(
        callExitAction(closeAppWhenCallEnds: true, endedOnScreen: false),
        CallExitAction.none,
      );
    });
  });

  test(
    'the call screen backgrounds the task instead of finishing the activity',
    () {
      final source = File('lib/call.dart').readAsStringSync();

      expect(
        source.contains("invokeMethod('moveToBack')"),
        isTrue,
        reason: 'The notification-opened call screen must background the task '
            'so the engine and the last page survive.',
      );
      expect(
        'SystemNavigator.pop()'.allMatches(source).length,
        2,
        reason:
            'Only the cold-start root close and the pre-answer minimize may '
            'finish the activity; the notification close must not.',
      );
    },
  );

  test('leaving a live video call screen opens the separate PiP window', () {
    final source = File('lib/call.dart').readAsStringSync();

    expect(
      source,
      matches(RegExp(
        r"_logCallEvent\('navigating_to_background'\);\s*_openPipWindowIfLive\(\);",
      )),
    );
    expect(source.contains('CallPipWindow.openIfLive('), isTrue);
  });
}
