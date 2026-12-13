import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the screen on while a video call is on screen.
///
/// Holders are counted, so a screen that is rebuilt while the old one is still
/// leaving never switches the lock off in the middle of a call.
class CallKeepAwake {
  CallKeepAwake._();

  static int _holders = 0;

  static Future<void> _platformToggle(bool enable) =>
      WakelockPlus.toggle(enable: enable);

  @visibleForTesting
  static Future<void> Function(bool enable) toggle = _platformToggle;

  static void hold() {
    _holders++;
    if (_holders == 1) _apply(true);
  }

  static void release() {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0) _apply(false);
  }

  @visibleForTesting
  static void reset() {
    _holders = 0;
    toggle = _platformToggle;
  }

  // A platform failure must never end or break a call.
  static void _apply(bool enable) {
    try {
      toggle(enable).catchError((Object _) {});
    } catch (_) {}
  }
}
