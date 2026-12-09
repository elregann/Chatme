import 'package:chatme/call_notification_handler.dart';
import 'package:chatme/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('notificationTapTarget', () {
    test('a ringing call opens the call screen, never the chat', () {
      expect(
        notificationTapTarget(
          notificationId: CallNotificationHandler.incomingCallNotificationId,
          actionId: null,
          payload: 'caller',
          hasActiveCall: false,
        ),
        NotificationTapTarget.incomingCall,
      );
    });

    test('an ongoing call opens the active call screen', () {
      expect(
        notificationTapTarget(
          notificationId: CallNotificationHandler.activeCallNotificationId,
          actionId: null,
          payload: 'peer',
          hasActiveCall: true,
        ),
        NotificationTapTarget.activeCall,
      );
    });

    test('a stale ongoing-call notification keeps the old chat fallback', () {
      expect(
        notificationTapTarget(
          notificationId: CallNotificationHandler.activeCallNotificationId,
          actionId: null,
          payload: 'peer',
          hasActiveCall: false,
        ),
        NotificationTapTarget.chat,
      );
    });

    test('a chat notification still opens the chat', () {
      expect(
        notificationTapTarget(
          notificationId: 42,
          actionId: null,
          payload: 'peer',
          hasActiveCall: false,
        ),
        NotificationTapTarget.chat,
      );
    });

    test('an action button is not a navigation tap', () {
      expect(
        notificationTapTarget(
          notificationId: CallNotificationHandler.incomingCallNotificationId,
          actionId: CallNotificationHandler.answerActionId,
          payload: 'caller',
          hasActiveCall: false,
        ),
        NotificationTapTarget.ignore,
      );
    });

    test('a tap without a payload is ignored', () {
      expect(
        notificationTapTarget(
          notificationId: 42,
          actionId: null,
          payload: null,
          hasActiveCall: false,
        ),
        NotificationTapTarget.ignore,
      );
      expect(
        notificationTapTarget(
          notificationId: 42,
          actionId: null,
          payload: '',
          hasActiveCall: false,
        ),
        NotificationTapTarget.ignore,
      );
    });
  });
}
