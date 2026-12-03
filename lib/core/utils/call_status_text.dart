// call_status_text.dart

import '../../call_manager.dart';

/// The terminal label shown while the call screen animates out.
///
/// Android has no terminal CallStyle state, so the ongoing notification is
/// removed instead of showing this text (see docs/calls/status-lifecycle.md).
const String callEndedLabel = 'Call ended';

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
}) {
  final bool isIncoming = direction == CallType.incoming;

  switch (state) {
    case CallState.idle:
    case CallState.initializing:
      return isIncoming ? 'Incoming Call' : 'Calling';
    case CallState.ringing:
      return isIncoming ? 'Incoming Call' : 'Ringing';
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
