import 'dart:typed_data';

import 'package:chatme/call_notification_handler.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AndroidNotificationDetails details(CallMediaType mediaType) =>
      CallNotificationHandler.incomingCallNotificationDetails(
        displayName: 'Ayu',
        callerPubkey: 'abcdef012345',
        mediaType: mediaType,
        avatarBytes: Uint8List.fromList(<int>[1, 2, 3]),
      );

  group('incoming call notification', () {
    test('a re-posted ring does not alert a second time', () {
      expect(details(CallMediaType.voice).onlyAlertOnce, isTrue);
      expect(details(CallMediaType.video).onlyAlertOnce, isTrue);
    });

    test('the first ring still launches over the lockscreen', () {
      final voice = details(CallMediaType.voice);

      expect(voice.fullScreenIntent, isTrue);
      expect(voice.importance, Importance.max);
      expect(voice.priority, Priority.max);
      expect(voice.ongoing, isTrue);
      expect(voice.autoCancel, isFalse);
      expect(voice.actions?.last.title, 'Answer');
    });

    test('video keeps the video answer label', () {
      expect(details(CallMediaType.video).actions?.last.title, 'Video');
    });

    test('the small icon matches the call media type', () {
      expect(details(CallMediaType.voice).icon, '@drawable/ic_stat_call');
      expect(
        details(CallMediaType.video).icon,
        '@drawable/ic_stat_video_call',
      );
    });
  });
}
