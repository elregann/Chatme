import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Per-chat mute preference, stored on this device only.
///
/// Value is the mute end time in epoch milliseconds, or [foreverValue] for
/// "Always". Missing key means not muted. A timed mute ends by itself because
/// [isMuted] compares against the current time.
class ChatMuteStore {
  ChatMuteStore._();

  static const String boxName = 'chat_mutes';
  static const int foreverValue = -1;

  static final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  static ValueListenable<int> get revision => _revision;

  static Box<int>? get _box => Hive.isBoxOpen(boxName) ? Hive.box<int>(boxName) : null;

  /// Opens the box on the main isolate. Idempotent.
  static Future<void> ensureOpen() async {
    if (Hive.isBoxOpen(boxName)) return;
    await Hive.openBox<int>(boxName);
  }

  /// Opens the box from a background isolate without compaction. The caller
  /// must not write to this box from a background isolate while the main app
  /// may own it.
  static Future<void> ensureOpenBackground() async {
    if (Hive.isBoxOpen(boxName)) return;
    await Hive.openBox<int>(boxName, compactionStrategy: (_, __) => false);
  }

  static int? mutedUntil(String pubkey) {
    final box = _box;
    if (box == null) return null;
    final value = box.get(pubkey);
    if (value == null) return null;
    if (value != foreverValue && value <= DateTime.now().millisecondsSinceEpoch) {
      // Expired: clean up lazily so the row loses its icon without a timer.
      box.delete(pubkey);
      _bump();
      return null;
    }
    return value;
  }

  static bool isMuted(String pubkey, {int? nowMs, bool cleanupExpired = true}) {
    final box = _box;
    if (box == null) return false;
    final value = box.get(pubkey);
    if (value == null) return false;
    if (value == foreverValue) return true;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (now >= value) {
      if (cleanupExpired) {
        box.delete(pubkey);
        _bump();
      }
      return false;
    }
    return true;
  }

  static Future<void> muteForever(String pubkey) => _put(pubkey, foreverValue);

  static Future<void> muteUntil(String pubkey, int untilEpochMs) => _put(pubkey, untilEpochMs);

  static Future<void> muteFor(String pubkey, Duration duration, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return muteUntil(pubkey, now + duration.inMilliseconds);
  }

  static Future<void> unmute(String pubkey) async {
    final box = _box;
    if (box == null || !box.containsKey(pubkey)) return;
    await box.delete(pubkey);
    _bump();
  }

  static Future<void> _put(String pubkey, int value) async {
    final box = _box;
    if (box == null) return;
    await box.put(pubkey, value);
    _bump();
  }

  static void _bump() {
    _revision.value++;
  }
}
