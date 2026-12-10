import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../call_manager.dart';

/// Whether the current video call is live enough to keep showing video.
bool isVideoCallPipLive({
  required CallState state,
  required bool isVideoCall,
  required bool callEnded,
  required bool hasError,
}) {
  if (!isVideoCall || callEnded || hasError) return false;
  return state == CallState.active ||
      state == CallState.connecting ||
      state == CallState.reconnecting;
}

/// Video overlay drawn over the whole activity while Android shows system PiP.
bool shouldShowSystemPipVideo({
  required bool inPictureInPicture,
  required CallState state,
  required bool isVideoCall,
  required bool callEnded,
  required bool hasError,
  required bool callScreenOpen,
}) {
  if (!inPictureInPicture || callScreenOpen) return false;
  return isVideoCallPipLive(
    state: state,
    isVideoCall: isVideoCall,
    callEnded: callEnded,
    hasError: hasError,
  );
}

/// Compact layout for the call screen only while the system PiP window is on.
bool useCallPipLayout({
  required bool inPictureInPicture,
  required bool callEnded,
}) {
  return inPictureInPicture && !callEnded;
}

/// Talks to [MainActivity] about Android's picture-in-picture window.
class CallPipBridge {
  CallPipBridge._();

  static const MethodChannel _channel = MethodChannel('com.chatme.app/task');

  /// Set by the native `onPictureInPictureModeChanged` callback.
  static final ValueNotifier<bool> inPictureInPicture =
      ValueNotifier<bool>(false);

  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Lets Android enter PiP by itself when the user leaves a live video call.
  static Future<void> setAutoEnter(bool enabled) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setPipEnabled', enabled);
    } catch (e) {
      debugPrint('[CallPip] setAutoEnter failed | $e');
    }
  }

  /// Moves the task out of the PiP window, for example when the call ends.
  static Future<void> exit() async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>('exitPip');
    } catch (e) {
      debugPrint('[CallPip] exit failed | $e');
    }
  }

  static void onNativePipModeChanged(bool active) {
    if (inPictureInPicture.value != active) {
      inPictureInPicture.value = active;
    }
  }
}
