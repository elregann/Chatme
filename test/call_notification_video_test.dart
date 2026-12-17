import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final handler = File('lib/call_notification_handler.dart').readAsStringSync();
  final payload =
      File('lib/core/utils/ongoing_call_style_payload.dart').readAsStringSync();
  final shim = File(
    'android/app/src/main/kotlin/com/elregann/chatme/OngoingCallStyleChannel.kt',
  ).readAsStringSync();

  test('both call notifications pick their small icon from the media type', () {
    expect('icon: callNotificationIcon(mediaType)'.allMatches(handler).length, 2);
  });

  test('the active call style payload carries video state and copy', () {
    expect(payload.contains("'isVideo': isVideo"), isTrue);
    expect(payload.contains("'contentText': contentText"), isTrue);
  });

  test('the android shim styles video calls with the video icon and copy', () {
    expect(shim.contains('KEY_IS_VIDEO'), isTrue);
    expect(shim.contains('KEY_CONTENT_TEXT'), isTrue);
    expect(shim.contains('"isVideo"'), isTrue);
    expect(shim.contains('"contentText"'), isTrue);
    expect(shim.contains('.setIsVideo(isVideo)'), isTrue);
    expect(shim.contains('.setContentText('), isTrue);
    expect(shim.contains('R.drawable.ic_stat_video_call'), isTrue);
    expect(shim.contains('R.drawable.ic_stat_call'), isTrue);
    expect(shim.contains('"Ongoing video call"'), isTrue);
  });
}
