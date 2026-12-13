import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app hosts the call PiP above the navigator', () {
    final main = File('lib/main.dart').readAsStringSync();

    expect(main, contains('builder: (context, child) => CallPipHost('));
    expect(main, contains("call.method == 'pipModeChanged'"));
    expect(main, contains('CallPipBridge.onNativePipModeChanged'));
  });

  test('the call screen reports when it opens and closes', () {
    final call = File('lib/call.dart').readAsStringSync();

    expect(
      call,
      contains('CallScreenNavigator.openScreensNotifier.value++'),
      reason: 'The host must hide the overlay whenever a call screen is open.',
    );
    expect(
      call,
      contains('CallScreenNavigator.openScreensNotifier.value--'),
      reason: 'The host must bring the overlay back when the route is gone.',
    );
    expect(
      call,
      contains('useCallPipLayout('),
      reason: 'A video call screen inside system PiP uses the compact layout.',
    );
  });
}
