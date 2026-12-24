import 'dart:async';

import 'package:chatme/services/global_people_search.dart';
import 'package:chatme/services/profile_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeConnection implements SearchRelayConnection {
  final _controller = StreamController<dynamic>();
  final List<String> sent = [];

  @override
  Stream<dynamic> get stream => _controller.stream;

  @override
  void send(String data) => sent.add(data);

  @override
  Future<void> close() async {
    await _controller.close();
  }

  void emit(Object data) => _controller.add(data);
}

void main() {
  group('GlobalPeopleSearch', () {
    test('merges Chatme directory first, dedupes, and ignores stale query',
        () async {
      final nostr = ProfileSearchService(
        relays: () => ['wss://relay.example'],
        connect: (_) => _FakeConnection(),
        timeout: const Duration(milliseconds: 10),
      );

      final directoryCalls = <String>[];
      final search = GlobalPeopleSearch(
        profileSearch: nostr,
        directorySearch: (query) async {
          directoryCalls.add(query);
          if (query == 'al') {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return [
              {
                'username': 'alice',
                'pubkey': 'a' * 64,
                'source': 'Chatme',
              }
            ];
          }
          return [
            {
              'username': 'alice2',
              'pubkey': 'b' * 64,
              'source': 'Chatme',
            }
          ];
        },
        debounceDuration: Duration.zero,
      );

      search.schedule('al');
      search.schedule('ali');
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(directoryCalls, contains('ali'));
      expect(search.results.map((r) => r['username']), ['alice2']);
      expect(search.isSearching, isFalse);
      expect(search.query, 'ali');

      search.dispose();
    });

    test('query shorter than 2 chars clears results and does not search',
        () async {
      var called = 0;
      final search = GlobalPeopleSearch(
        profileSearch: ProfileSearchService(
          relays: () => const [],
          connect: (_) => _FakeConnection(),
        ),
        directorySearch: (query) async {
          called++;
          return const [];
        },
        debounceDuration: Duration.zero,
      );

      search.schedule('a');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(called, 0);
      expect(search.results, isEmpty);
      expect(search.isSearching, isFalse);
      search.dispose();
    });
  });
}
