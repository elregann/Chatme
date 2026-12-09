// call_status_text.dart

import '../../call_manager.dart';
import '../../calls/call_media_type.dart';

/// The terminal label shown while the call screen animates out.
///
/// Android has no terminal CallStyle state, so the ongoing notification is
/// removed instead of showing this text (see docs/calls/status-lifecycle.md).
const String callEndedLabel = 'Call ended';

/// The pre-answer label of an incoming call screen.
String incomingCallLabel(CallMediaType mediaType) =>
    mediaType.isVideo ? 'Incoming Video Call' : 'Incoming Call';

/// Whether the incoming call screen should still offer Accept and Decline.
///
/// The latch on [callEnded] keeps both buttons through the `ending` -> `idle`
/// teardown, so a caller hanging up cannot collapse the bar to one button and
/// then bring the second one back.
bool incomingActionsPending({
  required bool isIncoming,
  required bool acceptedByMe,
  required CallState state,
  required bool callEnded,
}) {
  if (!isIncoming || acceptedByMe) return false;
  return state == CallState.idle || callEnded;
}

/// Canonical status label for every call surface.
///
/// The call screen, the floating call bar and the ongoing-call notification
/// all render this exact string, so a state transition cannot drift between
/// surfaces.
///
/// Returns `null` when the surface renders something else:
/// - [CallState.active]: the screen and the bar show the call duration; the
///   notification uses Android's own chronometer.
/// - [CallState.error]: the call screen has its own error UI and the ongoing
///   notification is already stopped.
///
/// [CallState.idle] keeps the pre-answer labels because an incoming call screen
/// is shown while the user has not answered yet.
String? callStatusText({
  required CallState state,
  required CallType direction,
  CallMediaType mediaType = CallMediaType.voice,
}) {
  final bool isIncoming = direction == CallType.incoming;
  final String incomingLabel = incomingCallLabel(mediaType);

  switch (state) {
    case CallState.idle:
    case CallState.initializing:
      return isIncoming ? incomingLabel : 'Calling';
    case CallState.ringing:
      return isIncoming ? incomingLabel : 'Ringing';
    case CallState.connecting:
      return 'Connecting';
    case CallState.active:
    case CallState.error:
      return null;
    case CallState.reconnecting:
      return 'Reconnecting';
    case CallState.ending:
      return callEndedLabel;
  }
}

/// Keeps the terminal label latched while the call screen animates out.
///
/// Without this, a `ending` -> `idle` transition during the exit animation
/// would make the screen fall back to "Calling"/"Incoming Call" for a frame.
/// Live states clear the latch so a reused screen never inherits "Call ended".
bool trackCallEnded({
  required bool ended,
  required CallState state,
}) {
  if (state == CallState.ending) return true;
  if (isLiveCallState(state)) return false;
  return ended;
}

/// What a finished call screen should do with the app.
enum CallExitAction {
  /// Leave the app as it is.
  none,

  /// Send the whole task to the background, keeping the activity and engine.
  moveTaskToBack,
}

/// Decides how a call screen leaves the app when the call ends.
///
/// A call opened from a notification can sit over the lockscreen. Closing it
/// must remove ChatMe from the lockscreen, but finishing the activity destroys
/// the Flutter engine and makes the next launch cold-start. Backgrounding the
/// task clears the lockscreen without losing the last page.
CallExitAction callExitAction({
  required bool closeAppWhenCallEnds,
  required bool endedOnScreen,
}) {
  if (!closeAppWhenCallEnds || !endedOnScreen) return CallExitAction.none;
  return CallExitAction.moveTaskToBack;
}
