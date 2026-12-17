import 'dart:io';

import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_notification_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice calls keep the phone icon, video calls use the video icon', () {
    expect(
      callNotificationIcon(CallMediaType.voice),
      '@drawable/ic_stat_call',
    );
    expect(
      callNotificationIcon(CallMediaType.video),
      '@drawable/ic_stat_video_call',
    );
  });

  test('the video status-bar icon drawable exists', () {
    final file = File(
      'android/app/src/main/res/drawable/ic_stat_video_call.xml',
    );
    expect(file.existsSync(), isTrue);
    final xml = file.readAsStringSync();
    expect(xml.contains('<vector'), isTrue);
    expect(xml.contains('android:fillColor="#FFFFFF"'), isTrue);
  });
}
