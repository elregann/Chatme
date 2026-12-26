import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

/// Chats pinned to the top of the Chats list.
///
/// The box maps a peer pubkey to the moment it was pinned. A pinned chat keeps
/// its place no matter what arrives in it: only the pin time orders pinned
/// chats, newest pin first, and message time or unread counts never move them.
class ChatPinStore {
  ChatPinStore._();

  static const String boxName = 'chat_pins';
  static const int maxPins = 5;

  static final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  static ValueListenable<int> get revision => _revision;

  static Box<int>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.box<int>(boxName) : null;

  static bool isPinned(String pubkey) => _box?.containsKey(pubkey) ?? false;

  static int get count => _box?.length ?? 0;

  /// Pin times by pubkey, for ordering.
  static Map<String, int> get pinTimes {
    final box = _box;
    if (box == null) return const <String, int>{};
    return {for (final key in box.keys) key as String: box.get(key) ?? 0};
  }

  /// Pins [pubkey] on top. Returns false, changing nothing, when the limit is
  /// already used by other chats.
  static Future<bool> pin(String pubkey, {int? nowMs}) async {
    final box = _box;
    if (box == null) return false;
    if (box.containsKey(pubkey)) return true;
    if (box.length >= maxPins) return false;
    var stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    for (final value in box.values) {
      if (value >= stamp) stamp = value + 1;
    }
    await box.put(pubkey, stamp);
    _bump();
    return true;
  }

  static Future<void> unpin(String pubkey) async {
    final box = _box;
    if (box == null || !box.containsKey(pubkey)) return;
    await box.delete(pubkey);
    _bump();
  }

  /// Drops pins whose chat no longer exists so they cannot use up the limit.
  static Future<void> pruneMissing(bool Function(String pubkey) exists) async {
    final box = _box;
    if (box == null) return;
    final stale = box.keys.cast<String>().where((key) => !exists(key)).toList();
    if (stale.isEmpty) return;
    await box.deleteAll(stale);
    _bump();
  }

  /// Orders [chats] in place: pinned first by pin time (newest pin on top),
  /// then the rest by [timeOf], newest first. With [pinsFirst] false every
  /// chat is ordered by [timeOf] alone.
  static void sortChats<T>(
    List<T> chats, {
    required String Function(T chat) pubkeyOf,
    required int Function(T chat) timeOf,
    bool pinsFirst = true,
    Map<String, int>? pins,
  }) {
    final order = pinsFirst ? (pins ?? pinTimes) : const <String, int>{};
    chats.sort((a, b) {
      final pinA = order[pubkeyOf(a)];
      final pinB = order[pubkeyOf(b)];
      if (pinA != null && pinB != null) return pinB.compareTo(pinA);
      if (pinA != null) return -1;
      if (pinB != null) return 1;
      return timeOf(b).compareTo(timeOf(a));
    });
  }

  static void _bump() {
    _revision.value++;
  }
}
