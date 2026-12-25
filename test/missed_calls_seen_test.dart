import 'package:chatme/models/call_log.dart';
import 'package:chatme/services/missed_calls_seen.dart';
import 'package:chatme/widgets/count_badge_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CallLog _log(String direction, int timestamp) => CallLog(
      id: '$direction$timestamp',
      peerPubkey: 'peer',
      peerName: 'Peer',
      direction: direction,
      timestamp: timestamp,
    );

void main() {
  test('only missed calls newer than the seen time are counted', () {
    final logs = [
      _log('missed', 100),
      _log('missed', 300),
      _log('missed', 400),
      _log('incoming', 500),
      _log('outgoing', 600),
    ];
    expect(MissedCallsSeen.unseenCount(logs, 0), 3);
    expect(MissedCallsSeen.unseenCount(logs, 100), 2);
    expect(MissedCallsSeen.unseenCount(logs, 400), 0);
    expect(MissedCallsSeen.unseenCount(const [], 0), 0);
  });

  test('the seen marker keeps the key the old Calls History dot used', () {
    expect(MissedCallsSeen.settingsKey, 'calls_history_seen_at');
  });

  testWidgets('the badge shows the count and hides at zero', (tester) async {
    Future<void> pump(int count) => tester.pumpWidget(
          MaterialApp(
            home: CountBadgeIcon(icon: Icons.call, count: count),
          ),
        );

    await pump(3);
    expect(find.text('3'), findsOneWidget);
    expect(find.byIcon(Icons.call), findsOneWidget);

    await pump(0);
    expect(find.text('0'), findsNothing);
    expect(find.byIcon(Icons.call), findsOneWidget);

    await pump(120);
    expect(find.text('99+'), findsOneWidget);
  });
}
