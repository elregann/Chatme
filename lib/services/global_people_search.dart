import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

import '../core/utils/debug_logger.dart';
import '../core/utils/key_utils.dart';
import 'profile_search_service.dart';

/// Shared global-people search used by Contacts and Chats search.
///
/// It merges Chatme directory rows first, then Nostr profile-search rows,
/// deduping by pubkey. It ignores stale results when the query changes.
class GlobalPeopleSearch extends ChangeNotifier {
  GlobalPeopleSearch({
    ProfileSearchService? profileSearch,
    Future<List<Map<String, String>>> Function(String query)? directorySearch,
    Duration debounceDuration = const Duration(milliseconds: 500),
  })  : _profileSearch = profileSearch ?? ProfileSearchService(),
        _directorySearch = directorySearch ?? searchChatmeDirectory,
        _debounceDuration = debounceDuration;

  final ProfileSearchService _profileSearch;
  final Future<List<Map<String, String>>> Function(String query) _directorySearch;
  final Duration _debounceDuration;

  Timer? _debounce;
  int _generation = 0;
  String _query = '';
  bool _isSearching = false;
  List<Map<String, String>> _results = const [];

  String get query => _query;
  bool get isSearching => _isSearching;
  List<Map<String, String>> get results => _results;

  /// Schedules a search after [debounceDuration]. Any in-flight request is
  /// cancelled and older results are ignored.
  void schedule(String rawQuery) {
    final query = rawQuery.trim();
    _query = query;
    _debounce?.cancel();
    _profileSearch.cancel();
    _generation++;

    if (query.length < 2) {
      _isSearching = false;
      _results = const [];
      notifyListeners();
      return;
    }

    _isSearching = true;
    _results = const [];
    notifyListeners();

    final generation = _generation;
    _debounce = Timer(_debounceDuration, () {
      unawaited(_run(query, generation));
    });
  }

  Future<void> _run(String query, int generation) async {
    var chatmeRows = <Map<String, String>>[];
    var nostrRows = <Map<String, String>>[];

    void publish() {
      if (generation != _generation) return;
      _results = _merge(chatmeRows, nostrRows);
      notifyListeners();
    }

    Future<void> fromChatme() async {
      final rows = await _directorySearch(query);
      if (generation != _generation) return;
      chatmeRows = rows;
      publish();
    }

    Future<void> fromNostr() async {
      List<ProfileSearchResult> results;
      try {
        results = await _profileSearch.search(query);
      } catch (e) {
        DebugLogger.log('[Search] Nostr search failed | $e', type: 'ERROR');
        return;
      }
      if (generation != _generation) return;
      nostrRows = [
        for (final result in results)
          {
            'username': result.label,
            'pubkey': result.pubkey,
            'source': 'Nostr',
            if (result.nip05 != null) 'nip05': result.nip05!,
          }
      ];
      publish();
    }

    await Future.wait([fromChatme(), fromNostr()]);

    if (generation != _generation) return;
    _isSearching = false;
    notifyListeners();
  }

  static List<Map<String, String>> _merge(
    List<Map<String, String>> chatmeRows,
    List<Map<String, String>> nostrRows,
  ) {
    final seen = <String>{};
    final merged = <Map<String, String>>[];
    for (final row in [...chatmeRows, ...nostrRows]) {
      final pubkey = KeyUtils.normalizeToHex(row['pubkey'] ?? '');
      if (pubkey.isEmpty || !seen.add(pubkey)) continue;
      merged.add(row);
    }
    return merged;
  }

  /// The names registered in Chatme's own directory.
  static Future<List<Map<String, String>>> searchChatmeDirectory(
    String query,
  ) async {
    try {
      final url = Uri.parse(
          'https://chatme-412d1-default-rtdb.asia-southeast1.firebasedatabase.app/usernames.json');
      final response = await http.get(url).timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return [];

      final data = jsonDecode(response.body);
      if (data is! Map) return [];

      final results = <Map<String, String>>[];
      data.forEach((username, pubkey) {
        if (username is! String) return;
        if (!username.toLowerCase().contains(query.toLowerCase())) return;
        results.add({
          'username': username,
          'pubkey': pubkey.toString(),
          'source': 'Chatme',
        });
      });
      results.sort((a, b) => (a['username'] ?? '')
          .toLowerCase()
          .compareTo((b['username'] ?? '').toLowerCase()));
      return results;
    } catch (e) {
      DebugLogger.log('[Search] Chatme directory search failed | $e',
          type: 'ERROR');
      return [];
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _profileSearch.cancel();
    super.dispose();
  }
}
