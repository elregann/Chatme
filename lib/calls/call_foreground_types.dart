import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Foreground service types for an ongoing call.
///
/// The camera type is only valid while the camera is really in use. Android 14
/// rejects it without the camera permission, so a call that has no local video
/// track asks for the microphone type alone.
Set<AndroidServiceForegroundType> ongoingCallForegroundTypes({
  required bool withCamera,
}) {
  return {
    AndroidServiceForegroundType.foregroundServiceTypeMicrophone,
    if (withCamera) AndroidServiceForegroundType.foregroundServiceTypeCamera,
  };
}
