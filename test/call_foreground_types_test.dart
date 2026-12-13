import 'package:chatme/calls/call_foreground_types.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a call without a local camera asks for the microphone type only', () {
    expect(
      ongoingCallForegroundTypes(withCamera: false),
      {AndroidServiceForegroundType.foregroundServiceTypeMicrophone},
    );
  });

  test('a call with a local camera adds the camera type', () {
    expect(
      ongoingCallForegroundTypes(withCamera: true),
      {
        AndroidServiceForegroundType.foregroundServiceTypeMicrophone,
        AndroidServiceForegroundType.foregroundServiceTypeCamera,
      },
    );
  });
}
