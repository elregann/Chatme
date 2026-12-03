import 'package:chatme/core/utils/relay_history_backfill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const pubkey = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const relayUrl = 'wss://relay.example.com';

  group('RelayHistoryBackfill', () {
    test('starts incoming and outgoing page-0 subscriptions with limit and until', () {
      final backfill = RelayHistoryBackfill(
        pageSize: 200,
        maxPages: 50,
      );

      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'chatme_1',
        myPubkey: pubkey,
        startUntilSec: 1700000000,
      );

      expect(reqs, hasLength(2));

      final incoming = reqs[0];
      expect(incoming.subId, 'chatme_1_bf_in_0');
      expect(incoming.filter['kinds'], [4, 7, 1059]);
      expect(incoming.filter['#p'], [pubkey]);
      expect(incoming.filter['until'], 1700000000);
      expect(incoming.filter['limit'], 200);
      expect(incoming.filter.containsKey('since'), isFalse);

      final outgoing = reqs[1];
      expect(outgoing.subId, 'chatme_1_bf_out_0');
      expect(outgoing.filter['kinds'], [4, 7, 1059]);
      expect(outgoing.filter['authors'], [pubkey]);
      expect(outgoing.filter['until'], 1700000000);
      expect(outgoing.filter['limit'], 200);
      expect(outgoing.filter.containsKey('since'), isFalse);

      expect(backfill.isBackfillSubId('chatme_1_bf_in_0'), isTrue);
      expect(backfill.isBackfillSubId('chatme_1_bf_out_0'), isTrue);
      expect(backfill.isBackfillSubId('chatme_1_incoming'), isFalse);
    });

    test('paginates backward on EOSE until relay returns empty page', () {
      final backfill = RelayHistoryBackfill(pageSize: 2, maxPages: 10);
      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'sub',
        myPubkey: pubkey,
        startUntilSec: 1000,
      );
      final inSub0 = reqs[0].subId;

      // Page 0 receives 2 events down to created_at = 800
      backfill.onEvent(relayUrl, inSub0, 'evt1', 900);
      backfill.onEvent(relayUrl, inSub0, 'evt2', 800);

      final step1 = backfill.onEose(relayUrl, inSub0);
      expect(step1, isNotNull);
      expect(step1!.closeSubId, inSub0);
      expect(step1.nextReq, isNotNull);
      expect(step1.nextReq!.subId, 'sub_bf_in_1');
      expect(step1.nextReq!.filter['until'], 800);

      // Page 1 receives 1 duplicate at boundary (800) and 1 older event (650)
      final inSub1 = step1.nextReq!.subId;
      backfill.onEvent(relayUrl, inSub1, 'evt2', 800);
      backfill.onEvent(relayUrl, inSub1, 'evt3', 650);

      final step2 = backfill.onEose(relayUrl, inSub1);
      expect(step2, isNotNull);
      expect(step2!.closeSubId, inSub1);
      expect(step2.nextReq, isNotNull);
      expect(step2.nextReq!.subId, 'sub_bf_in_2');
      expect(step2.nextReq!.filter['until'], 650);

      // Page 2 receives 0 events -> done
      final inSub2 = step2.nextReq!.subId;
      final step3 = backfill.onEose(relayUrl, inSub2);
      expect(step3, isNotNull);
      expect(step3!.closeSubId, inSub2);
      expect(step3.nextReq, isNull);
    });

    test('stops when EOSE returns only already-seen boundary events', () {
      final backfill = RelayHistoryBackfill(pageSize: 100, maxPages: 10);
      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'sub',
        myPubkey: pubkey,
        startUntilSec: 1000,
      );
      final inSub0 = reqs[0].subId;

      // Relay has an internal cap smaller than pageSize (e.g. 2 events)
      backfill.onEvent(relayUrl, inSub0, 'e1', 900);
      backfill.onEvent(relayUrl, inSub0, 'e2', 700);
      final step1 = backfill.onEose(relayUrl, inSub0);
      expect(step1!.nextReq, isNotNull);

      // Next page only returns 'e2' again (no new events) -> stop
      final inSub1 = step1.nextReq!.subId;
      backfill.onEvent(relayUrl, inSub1, 'e2', 700);
      final step2 = backfill.onEose(relayUrl, inSub1);
      expect(step2!.closeSubId, inSub1);
      expect(step2.nextReq, isNull);
    });

    test('strictly decreases until when all events share cursor timestamp', () {
      final backfill = RelayHistoryBackfill(pageSize: 2, maxPages: 10);
      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'sub',
        myPubkey: pubkey,
        startUntilSec: 500,
      );
      final inSub0 = reqs[0].subId;

      backfill.onEvent(relayUrl, inSub0, 'e1', 500);
      backfill.onEvent(relayUrl, inSub0, 'e2', 500);

      final step1 = backfill.onEose(relayUrl, inSub0);
      expect(step1!.nextReq, isNotNull);
      expect(step1.nextReq!.filter['until'], 499);
    });

    test('respects maxPages safety cap', () {
      final backfill = RelayHistoryBackfill(pageSize: 1, maxPages: 2);
      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'sub',
        myPubkey: pubkey,
        startUntilSec: 1000,
      );

      // Page 0
      backfill.onEvent(relayUrl, reqs[0].subId, 'e1', 900);
      final step1 = backfill.onEose(relayUrl, reqs[0].subId);
      expect(step1!.nextReq, isNotNull);

      // Page 1 (reaches maxPages = 2) -> must stop
      backfill.onEvent(relayUrl, step1.nextReq!.subId, 'e2', 800);
      final step2 = backfill.onEose(relayUrl, step1.nextReq!.subId);
      expect(step2!.nextReq, isNull);
    });

    test('onClosed and removeRelay stop active streams cleanly', () {
      final backfill = RelayHistoryBackfill();
      final reqs = backfill.startRelay(
        relayUrl: relayUrl,
        baseSubId: 'sub',
        myPubkey: pubkey,
        startUntilSec: 1000,
      );

      backfill.onClosed(relayUrl, reqs[0].subId);
      backfill.onEvent(relayUrl, reqs[0].subId, 'e1', 900);
      expect(backfill.onEose(relayUrl, reqs[0].subId), isNull);

      // Outgoing stream is still active until removed
      backfill.onEvent(relayUrl, reqs[1].subId, 'e2', 900);
      expect(backfill.onEose(relayUrl, reqs[1].subId), isNotNull);

      backfill.removeRelay(relayUrl);
      expect(backfill.isBackfillSubId(reqs[1].subId), isFalse);
    });
  });
}
