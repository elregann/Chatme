// lib/core/utils/call_signal_push_id.dart
//
// Push ids for call signals. The relay already gives every call signal a Rumor
// id, and the callee receives that exact same id. Reusing it for the Cloudflare
// push lets the FCM handler and the local call teardown claim one notification
// dedup flag, exactly like a normal chat message.

class CallSignalPushId {
  const CallSignalPushId._();

  static String offer(String rumorId) => 'call_$rumorId';

  static String cancel(String rumorId) => 'cancel_$rumorId';
}
