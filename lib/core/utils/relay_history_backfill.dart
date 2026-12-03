// lib/core/utils/relay_history_backfill.dart
//
// Per-relay backward pagination state machine for restoring full DM history
// (NIP-04, NIP-25 reactions, NIP-17/NIP-59 gift wraps) without a fixed 30-day
// cutoff. Each relay is paginated independently using `until` + `limit` until
// an EOSE returns no new events, so every relay delivers as much history as it
// retains.

import 'dart:convert';

/// A single Nostr `REQ` descriptor produced by [RelayHistoryBackfill].
class BackfillRequest {
  final String subId;
  final Map<String, dynamic> filter;

  const BackfillRequest({
    required this.subId,
    required this.filter,
  });

  String encodeReq() => jsonEncode(['REQ', subId, filter]);
}

/// Action returned when a backfill page receives `EOSE`.
class BackfillEoseResult {
  final String closeSubId;
  final BackfillRequest? nextReq;

  const BackfillEoseResult({
    required this.closeSubId,
    this.nextReq,
  });
}

enum _BackfillDirection { incoming, outgoing }

class _BackfillStream {
  final String relayUrl;
  final String baseSubId;
  final String myPubkey;
  final _BackfillDirection direction;
  final int pageSize;
  final int maxPages;

  int page = 0;
  int cursorUntil;
  String activeSubId;
  int eventsInPage = 0;
  int newEventsInPage = 0;
  int? oldestCreatedAt;
  final Set<String> seenEventIds = <String>{};

  _BackfillStream({
    required this.relayUrl,
    required this.baseSubId,
    required this.myPubkey,
    required this.direction,
    required this.cursorUntil,
    required this.pageSize,
    required this.maxPages,
  }) : activeSubId = _formatSubId(baseSubId, direction, 0);

  static String _formatSubId(
    String baseSubId,
    _BackfillDirection direction,
    int page,
  ) {
    final tag = direction == _BackfillDirection.incoming ? 'in' : 'out';
    return '${baseSubId}_bf_${tag}_$page';
  }

  BackfillRequest currentRequest() {
    final filter = <String, dynamic>{
      'kinds': RelayHistoryBackfill.backfillKinds,
      if (direction == _BackfillDirection.incoming) '#p': [myPubkey],
      if (direction == _BackfillDirection.outgoing) 'authors': [myPubkey],
      'until': cursorUntil,
      'limit': pageSize,
    };
    return BackfillRequest(subId: activeSubId, filter: filter);
  }

  void recordEvent(String eventId, int createdAt) {
    eventsInPage++;
    if (eventId.isEmpty || seenEventIds.add(eventId)) {
      newEventsInPage++;
    }
    if (oldestCreatedAt == null || createdAt < oldestCreatedAt!) {
      oldestCreatedAt = createdAt;
    }
  }

  BackfillEoseResult advanceOnEose() {
    final finishedSubId = activeSubId;
    if (eventsInPage == 0 ||
        newEventsInPage == 0 ||
        oldestCreatedAt == null ||
        page + 1 >= maxPages) {
      return BackfillEoseResult(closeSubId: finishedSubId);
    }

    var nextUntil = oldestCreatedAt!;
    if (nextUntil >= cursorUntil) {
      nextUntil = cursorUntil - 1;
    }
    if (nextUntil < 0) {
      return BackfillEoseResult(closeSubId: finishedSubId);
    }

    page++;
    cursorUntil = nextUntil;
    activeSubId = _formatSubId(baseSubId, direction, page);
    eventsInPage = 0;
    newEventsInPage = 0;
    oldestCreatedAt = null;
    // Keep seenEventIds bounded across long histories; we only need overlap
    // protection between adjacent pages.
    if (seenEventIds.length > 5000) {
      final keep = seenEventIds.skip(seenEventIds.length - 1000).toList();
      seenEventIds
        ..clear()
        ..addAll(keep);
    }

    return BackfillEoseResult(
      closeSubId: finishedSubId,
      nextReq: currentRequest(),
    );
  }
}

/// Coordinates backward `until`-paginated history backfill across relays.
class RelayHistoryBackfill {
  static const List<int> backfillKinds = [4, 7, 1059];
  static const int defaultPageSize = 200;
  static const int defaultMaxPages = 100;

  final int pageSize;
  final int maxPages;

  /// Active streams keyed by `$relayUrl::$subId`.
  final Map<String, _BackfillStream> _streamsByKey = {};

  /// Known backfill subscription IDs across active streams.
  final Set<String> _activeSubIds = {};

  RelayHistoryBackfill({
    this.pageSize = defaultPageSize,
    this.maxPages = defaultMaxPages,
  });

  String _key(String relayUrl, String subId) => '$relayUrl::$subId';

  bool isBackfillSubId(String subId) => _activeSubIds.contains(subId);

  /// Starts (or resets) incoming and outgoing backfill streams for [relayUrl].
  List<BackfillRequest> startRelay({
    required String relayUrl,
    required String baseSubId,
    required String myPubkey,
    required int startUntilSec,
  }) {
    removeRelay(relayUrl);

    final incoming = _BackfillStream(
      relayUrl: relayUrl,
      baseSubId: baseSubId,
      myPubkey: myPubkey,
      direction: _BackfillDirection.incoming,
      cursorUntil: startUntilSec,
      pageSize: pageSize,
      maxPages: maxPages,
    );
    final outgoing = _BackfillStream(
      relayUrl: relayUrl,
      baseSubId: baseSubId,
      myPubkey: myPubkey,
      direction: _BackfillDirection.outgoing,
      cursorUntil: startUntilSec,
      pageSize: pageSize,
      maxPages: maxPages,
    );

    _register(incoming);
    _register(outgoing);

    return [incoming.currentRequest(), outgoing.currentRequest()];
  }

  void _register(_BackfillStream stream) {
    _streamsByKey[_key(stream.relayUrl, stream.activeSubId)] = stream;
    _activeSubIds.add(stream.activeSubId);
  }

  void _unregister(String relayUrl, String subId) {
    _streamsByKey.remove(_key(relayUrl, subId));
    if (!_streamsByKey.values.any((s) => s.activeSubId == subId)) {
      _activeSubIds.remove(subId);
    }
  }

  /// Records an incoming `EVENT` for [subId] on [relayUrl].
  void onEvent(String relayUrl, String subId, String eventId, int createdAt) {
    final stream = _streamsByKey[_key(relayUrl, subId)];
    stream?.recordEvent(eventId, createdAt);
  }

  /// Advances pagination when [subId] on [relayUrl] receives `EOSE`.
  /// Returns `null` when [subId] is not an active backfill subscription.
  BackfillEoseResult? onEose(String relayUrl, String subId) {
    final stream = _streamsByKey[_key(relayUrl, subId)];
    if (stream == null) return null;

    _unregister(relayUrl, subId);
    final result = stream.advanceOnEose();
    if (result.nextReq != null) {
      _register(stream);
    }
    return result;
  }

  /// Stops tracking [subId] on [relayUrl] after a `CLOSED` message.
  void onClosed(String relayUrl, String subId) {
    _unregister(relayUrl, subId);
  }

  /// Clears all active backfill streams for [relayUrl].
  void removeRelay(String relayUrl) {
    final prefix = '$relayUrl::';
    final keys = _streamsByKey.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      final stream = _streamsByKey.remove(k);
      if (stream != null) {
        _unregister(relayUrl, stream.activeSubId);
      }
    }
  }

  /// Clears all active backfill streams across all relays.
  void clear() {
    _streamsByKey.clear();
    _activeSubIds.clear();
  }
}
