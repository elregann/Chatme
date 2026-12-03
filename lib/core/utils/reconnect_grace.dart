// reconnect_grace.dart

import 'dart:async';

/// A one-shot delay before a transport hiccup is surfaced as "Reconnecting".
///
/// ICE `disconnected` is explicitly transient: it may resolve on its own
/// without any application action. A remote hangup also reaches Chatme through
/// NIP-17 relays slightly after the media path closes, so reacting to the
/// first ICE event makes a normal hangup look like a network failure.
///
/// The call stays in its last stable state for [duration]; only the visible
/// transition to "Reconnecting" waits. Recovery itself starts when the timer
/// elapses, or immediately if ICE reconnects or the peer hangs up.
class ReconnectGrace {
  ReconnectGrace({
    required this.duration,
    required void Function() onElapsed,
  }) : _onElapsed = onElapsed;

  final Duration duration;
  final void Function() _onElapsed;

  Timer? _timer;

  bool get isPending => _timer != null;

  /// Starts the window unless one is already running.
  ///
  /// Returns `true` when this call actually scheduled the timer, so callers
  /// can log the transition exactly once.
  bool start() {
    if (_timer != null) return false;
    _timer = Timer(duration, _fire);
    return true;
  }

  /// Cancels a pending window. Safe to call at any time.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void _fire() {
    _timer = null;
    _onElapsed();
  }
}
