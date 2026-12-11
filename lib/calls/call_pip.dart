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

/// Whether leaving the call screen should open the separate PiP window.
bool shouldOpenCallPipWindow({
  required bool isAndroid,
  required bool inPictureInPicture,
  required CallState state,
  required bool isVideoCall,
  required bool callEnded,
  required bool hasError,
}) {
  if (!isAndroid || inPictureInPicture) return false;
  return isVideoCallPipLive(
    state: state,
    isVideoCall: isVideoCall,
    callEnded: callEnded,
    hasError: hasError,
  );
}

/// The remote video track id the native window should render. The id seen by
/// `onTrack` wins; the stream's own track list is only a fallback.
String? pickCallPipTrackId({
  required String? tracked,
  required List<String> streamTrackIds,
}) {
  if (tracked != null && tracked.isNotEmpty) return tracked;
  for (final id in streamTrackIds) {
    if (id.isNotEmpty) return id;
  }
  return null;
}

/// What the native PiP window needs to draw the remote side of the call.
Map<String, Object> callPipWindowPayload({
  required String? trackId,
  required String name,
  required bool cameraOn,
}) {
  final hasTrack = trackId != null && trackId.isNotEmpty;
  return {
    'trackId': hasTrack ? trackId : '',
    'name': name,
    'cameraOn': cameraOn && hasTrack,
  };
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

/// Separate native PiP window (its own task) that shows only the remote video,
/// so the page the user came from stays full screen behind it.
class CallPipWindow {
  CallPipWindow._();

  static const MethodChannel _channel = MethodChannel('com.chatme.app/task');

  static Map<String, Object> _payload(CallManager manager) {
    final tracks = manager.remoteRenderer?.srcObject?.getVideoTracks() ?? [];
    final trackId = pickCallPipTrackId(
      tracked: manager.remoteVideoTrackId,
      streamTrackIds: [for (final t in tracks) t.id ?? ''],
    );
    final payload = callPipWindowPayload(
      trackId: trackId,
      name: manager.activePeerName ?? '',
      cameraOn: manager.isRemoteCameraOn,
    );
    debugPrint(
      '[CallPip] payload trackId=${payload['trackId']} '
      'cameraOn=${payload['cameraOn']} streamTracks=${tracks.length}',
    );
    return payload;
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    if (!CallPipBridge.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (e) {
      debugPrint('[CallPip] $method failed | $e');
    }
  }

  static Future<void> openIfLive(
    CallManager manager, {
    bool callEnded = false,
    bool hasError = false,
  }) async {
    final allowed = shouldOpenCallPipWindow(
      isAndroid: CallPipBridge.isAndroid,
      inPictureInPicture: CallPipBridge.inPictureInPicture.value,
      state: manager.callState,
      isVideoCall: manager.isVideoCall,
      callEnded: callEnded,
      hasError: hasError,
    );
    if (!allowed) return;
    await _invoke('showPipWindow', _payload(manager));
  }

  static Future<void> sync(CallManager manager) =>
      _invoke('updatePipWindow', _payload(manager));

  static Future<void> close() => _invoke('closePipWindow');
}
