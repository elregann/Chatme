import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final callHandler = File('lib/call_notification_handler.dart').readAsStringSync();
  final notificationHandler = File('lib/notification_handler.dart').readAsStringSync();

  test('dormant simple notification helper is removed', () {
    expect(callHandler.contains('showNotification'), isFalse);
    expect(notificationHandler.contains('showNotification'), isFalse);
    expect(callHandler.contains('chat_me_urgent_channel'), isFalse);
  });

  test('active call notification methods are preserved', () {
    for (final method in [
      'showIncomingCall',
      'cancelIncomingCall',
      'startOngoingCall',
      'stopOngoingCall',
    ]) {
      expect(callHandler.contains(method), isTrue, reason: '$method must stay');
    }
    expect(notificationHandler.contains('_channelId'), isTrue);
  });
}
