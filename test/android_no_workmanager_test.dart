import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final mainActivity = File(
    'android/app/src/main/kotlin/com/elregann/chatme/MainActivity.kt',
  ).readAsStringSync();

  test('Android app no longer depends on WorkManager', () {
    expect(gradle.contains('androidx.work'), isFalse);
    expect(mainActivity.contains('androidx.work.WorkManager'), isFalse);
    expect(mainActivity.contains('WorkManager.getInstance'), isFalse);
    expect(mainActivity.contains('nostr_reconnect'), isFalse);
  });

  test('Android app keeps the shortcut and call-style channels', () {
    expect(mainActivity.contains('SHORTCUT_CHANNEL'), isTrue);
    expect(mainActivity.contains('OngoingCallStyleChannel.register'), isTrue);
  });
}
