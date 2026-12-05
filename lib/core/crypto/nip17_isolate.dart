// lib/core/crypto/nip17_isolate.dart
//
// Offloads NIP-17 gift-wrap crypto to a background isolate.
//
// Wrapping/unwrapping a gift wrap performs several ECDH scalar
// multiplications, NIP-44 encryption/decryption and Schnorr signing. The
// pure-Dart implementation takes tens of milliseconds per operation, which
// is enough to drop frames when it runs on the UI isolate while a call is
// being set up or torn down (every ICE signal is gift-wrapped).
//
// `compute` runs the callback in a short-lived isolate on native platforms and
// transparently falls back to running inline on the web, where isolates are not
// available.
//
// Only plain maps/strings/ints cross the isolate boundary so both platforms
// stay happy, and the result is rebuilt into the usual NIP-17 value objects.
//
// Bursts (account restore, cold start after downtime) arrive many gift wraps
// at once: [unwrapBatch] unwraps a whole batch inside ONE isolate call, so
// the spawn cost is paid per batch instead of per message.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'nip17.dart';

class Nip17Isolate {
  Nip17Isolate._();

  /// A relay burst can deliver many gift wraps at once. Spawning one isolate
  /// per message would cause an isolate storm on low-end devices, while fully
  /// serializing could delay an incoming call offer behind a long backlog.
  /// A small concurrency cap keeps decryption off the UI thread and leaves a
  /// slot free for time-sensitive signals.
  static const int _maxConcurrentUnwraps = 2;
  static int _activeUnwraps = 0;
  static final List<Completer<void>> _unwrapWaiters = <Completer<void>>[];

  static Future<void> _acquireUnwrapSlot() {
    if (_activeUnwraps < _maxConcurrentUnwraps) {
      _activeUnwraps++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _unwrapWaiters.add(completer);
    return completer.future;
  }

  static void _releaseUnwrapSlot() {
    if (_unwrapWaiters.isNotEmpty) {
      // Hand the slot directly to the next waiter.
      _unwrapWaiters.removeAt(0).complete();
    } else {
      _activeUnwraps--;
    }
  }

  /// Same contract as [Nip17.wrap], but the CPU-heavy work runs off the UI
  /// isolate.
  static Future<Nip17Wrapped> wrap({
    required String plaintext,
    required String senderPrivkey,
    required String senderPubkey,
    required String receiverPubkey,
    int kind = Nip17.kindRumor,
    List<List<String>>? customTags,
  }) async {
    final result = await compute(_wrapInIsolate, <String, dynamic>{
      'plaintext': plaintext,
      'senderPrivkey': senderPrivkey,
      'senderPubkey': senderPubkey,
      'receiverPubkey': receiverPubkey,
      'kind': kind,
      'customTags': customTags,
    });

    return Nip17Wrapped(
      giftWrap: Map<String, dynamic>.from(result['giftWrap'] as Map),
      giftWrapId: result['giftWrapId'] as String,
      rumorId: result['rumorId'] as String,
      rumorTimestamp: result['rumorTimestamp'] as int,
    );
  }

  /// Same contract as [Nip17.wrapMulti], but the CPU-heavy work runs off the
  /// UI isolate. One send wraps the same rumor for the receiver and for
  /// ourselves, which is four ECDH multiplications and four signatures.
  static Future<List<Nip17Wrapped>> wrapMulti({
    required String plaintext,
    required String senderPrivkey,
    required String senderPubkey,
    required List<String> receiverPubkeys,
    String? rumorReceiverPubkey,
    String? replyToId,
    int? forcedTimestampSec,
    int kind = Nip17.kindRumor,
    List<List<String>>? customTags,
  }) async {
    final results = await compute(_wrapMultiInIsolate, <String, dynamic>{
      'plaintext': plaintext,
      'senderPrivkey': senderPrivkey,
      'senderPubkey': senderPubkey,
      'receiverPubkeys': receiverPubkeys,
      'rumorReceiverPubkey': rumorReceiverPubkey,
      'replyToId': replyToId,
      'forcedTimestampSec': forcedTimestampSec,
      'kind': kind,
      'customTags': customTags,
    });

    return <Nip17Wrapped>[
      for (final r in results as List)
        Nip17Wrapped(
          giftWrap: Map<String, dynamic>.from((r as Map)['giftWrap'] as Map),
          giftWrapId: r['giftWrapId'] as String,
          rumorId: r['rumorId'] as String,
          rumorTimestamp: r['rumorTimestamp'] as int,
        ),
    ];
  }

  /// Same contract as [Nip17.unwrap], but the CPU-heavy work runs off the UI
  /// isolate.
  static Future<Nip17Result> unwrap({
    required Map<String, dynamic> giftWrapEvent,
    required String receiverPrivkey,
    required String receiverPubkey,
  }) async {
    final batch = await unwrapBatch(
      giftWrapEvents: [giftWrapEvent],
      receiverPrivkey: receiverPrivkey,
      receiverPubkey: receiverPubkey,
    );
    final result = batch.first;
    if (result == null) {
      throw Exception('NIP-17 unwrap failed');
    }
    return result;
  }

  /// Unwraps many gift wraps in ONE isolate call. Returns one entry per
  /// input event, in order: `null` where that single event failed to
  /// unwrap (one bad event must not kill the whole batch — the caller
  /// treats a null like the old single-message failure, so other relay
  /// copies can retry it).
  static Future<List<Nip17Result?>> unwrapBatch({
    required List<Map<String, dynamic>> giftWrapEvents,
    required String receiverPrivkey,
    required String receiverPubkey,
  }) async {
    if (giftWrapEvents.isEmpty) return const <Nip17Result?>[];
    await _acquireUnwrapSlot();
    try {
      final results = await compute(_unwrapBatchInIsolate, <String, dynamic>{
        'events': giftWrapEvents,
        'receiverPrivkey': receiverPrivkey,
        'receiverPubkey': receiverPubkey,
      });

      return <Nip17Result?>[
        for (final r in results as List)
          r == null
              ? null
              : _resultFromMap(Map<String, dynamic>.from(r as Map)),
      ];
    } finally {
      _releaseUnwrapSlot();
    }
  }

  static Nip17Result _resultFromMap(Map<String, dynamic> result) {
    return Nip17Result(
      plaintext: result['plaintext'] as String,
      senderPubkey: result['senderPubkey'] as String,
      receiverPubkey: result['receiverPubkey'] as String,
      timestamp: result['timestamp'] as int,
      rumorId: result['rumorId'] as String,
      replyToId: result['replyToId'] as String?,
      rumorTags: (result['rumorTags'] as List)
          .map<List<String>>(
            (tag) => (tag as List).map((value) => value.toString()).toList(),
          )
          .toList(),
      rumorKind: result['rumorKind'] as int,
    );
  }
}

Future<Map<String, dynamic>> _wrapInIsolate(Map<String, dynamic> args) async {
  final wrapped = await Nip17.wrap(
    plaintext: args['plaintext'] as String,
    senderPrivkey: args['senderPrivkey'] as String,
    senderPubkey: args['senderPubkey'] as String,
    receiverPubkey: args['receiverPubkey'] as String,
    kind: args['kind'] as int,
    customTags: (args['customTags'] as List?)
        ?.map<List<String>>(
          (tag) => (tag as List).map((value) => value.toString()).toList(),
        )
        .toList(),
  );

  return <String, dynamic>{
    'giftWrap': wrapped.giftWrap,
    'giftWrapId': wrapped.giftWrapId,
    'rumorId': wrapped.rumorId,
    'rumorTimestamp': wrapped.rumorTimestamp,
  };
}

Future<List<Map<String, dynamic>>> _wrapMultiInIsolate(
    Map<String, dynamic> args) async {
  final wrapped = await Nip17.wrapMulti(
    plaintext: args['plaintext'] as String,
    senderPrivkey: args['senderPrivkey'] as String,
    senderPubkey: args['senderPubkey'] as String,
    receiverPubkeys: (args['receiverPubkeys'] as List).cast<String>(),
    rumorReceiverPubkey: args['rumorReceiverPubkey'] as String?,
    replyToId: args['replyToId'] as String?,
    forcedTimestampSec: args['forcedTimestampSec'] as int?,
    kind: args['kind'] as int,
    customTags: (args['customTags'] as List?)
        ?.map<List<String>>(
          (tag) => (tag as List).map((value) => value.toString()).toList(),
        )
        .toList(),
  );

  return <Map<String, dynamic>>[
    for (final w in wrapped)
      <String, dynamic>{
        'giftWrap': w.giftWrap,
        'giftWrapId': w.giftWrapId,
        'rumorId': w.rumorId,
        'rumorTimestamp': w.rumorTimestamp,
      },
  ];
}

Future<List<Map<String, dynamic>?>> _unwrapBatchInIsolate(
    Map<String, dynamic> args) async {
  final receiverPrivkey = args['receiverPrivkey'] as String;
  final receiverPubkey = args['receiverPubkey'] as String;

  final out = <Map<String, dynamic>?>[];
  for (final event in (args['events'] as List).cast<Map<String, dynamic>>()) {
    try {
      final result = await Nip17.unwrap(
        giftWrapEvent: event,
        receiverPrivkey: receiverPrivkey,
        receiverPubkey: receiverPubkey,
      );

      out.add(<String, dynamic>{
        'plaintext': result.plaintext,
        'senderPubkey': result.senderPubkey,
        'receiverPubkey': result.receiverPubkey,
        'timestamp': result.timestamp,
        'rumorId': result.rumorId,
        'replyToId': result.replyToId,
        'rumorTags': result.rumorTags,
        'rumorKind': result.rumorKind,
      });
    } catch (_) {
      out.add(null);
    }
  }
  return out;
}
