// chat_drafts.dart
//
// Per-peer composer drafts kept on this device. A draft is written while the
// user types (debounced) and restored when the room is opened again, so
// leaving a chat never loses a half-written message.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

class ChatDrafts {
  ChatDrafts._();

  static const String boxName = 'drafts';

  /// Bumped whenever a draft changes so the chat list repaints its previews.
  static final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// True when the box changed after the last revision bump. The composer
  /// saves silently while typing, so a silent removal still has to reach the
  /// list on the final save.
  static bool _listStale = false;

  static ValueListenable<int> get revision => _revision;

  static Box<String>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.box<String>(boxName) : null;

  static String? read(String pubkey) {
    final text = _box?.get(pubkey);
    return (text == null || text.trim().isEmpty) ? null : text;
  }

  static void write(String pubkey, String text, {bool notify = true}) {
    final box = _box;
    if (box == null) return;

    if (text.trim().isEmpty) {
      if (box.containsKey(pubkey)) {
        box.delete(pubkey);
        _listStale = true;
      }
    } else if (box.get(pubkey) != text) {
      box.put(pubkey, text);
      _listStale = true;
    }
    if (notify) _publish();
  }

  static void clear(String pubkey) {
    final box = _box;
    if (box == null || !box.containsKey(pubkey)) return;
    box.delete(pubkey);
    _listStale = true;
    _publish();
  }

  // Deferred so a save from dispose never marks another widget dirty while
  // the tree is locked.
  static void _publish() {
    if (!_listStale) return;
    _listStale = false;
    scheduleMicrotask(() => _revision.value++);
  }
}
