import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

  test('FCM default notification channel matches the channel created by the app', () {
    final chatHandler = File('lib/chat_notification_handler.dart').readAsStringSync();
    final match = RegExp(
      r"static const String channelId = '([^']+)';",
    ).firstMatch(chatHandler);

    expect(match, isNotNull);
    final channelId = match!.group(1);

    expect(manifest, contains('android:name="com.google.firebase.messaging.default_notification_channel_id"'));
    expect(manifest, contains('android:value="$channelId"'));
  });

  test('manifest does not request unused boot or keyguard permissions', () {
    expect(manifest.contains('android.permission.RECEIVE_BOOT_COMPLETED'), isFalse);
    expect(manifest.contains('android.permission.DISABLE_KEYGUARD'), isFalse);
  });

  test('manifest keeps the intentional incoming-call screen flags', () {
    expect(manifest.contains('android.permission.USE_FULL_SCREEN_INTENT'), isTrue);
    expect(manifest.contains('android:showWhenLocked="true"'), isTrue);
    expect(manifest.contains('android:turnScreenOn="true"'), isTrue);
  });

  test('the activity supports a portrait picture-in-picture window', () {
    expect(manifest.contains('android:supportsPictureInPicture="true"'), isTrue);

    final layout = RegExp(r'<layout[^>]*>').firstMatch(manifest)?.group(0) ?? '';
    expect(layout, contains('android:minWidth="108dp"'));
    expect(layout, contains('android:minHeight="192dp"'));
  });

  test('the PiP window reads tracks from the plugin of the call engine', () {
    final activity = File(
      'android/app/src/main/kotlin/com/elregann/chatme/MainActivity.kt',
    ).readAsStringSync();

    expect(
      'PipVideoActivity.plugin = flutterEngine.plugins'.allMatches(activity).length,
      2,
    );
    expect(activity.contains('get(FlutterWebRTCPlugin::class.java)'), isTrue);
  });

  test('main stops auto entering PiP before the PiP window starts', () {
    final pip = File(
      'android/app/src/main/kotlin/com/elregann/chatme/PipVideoActivity.kt',
    ).readAsStringSync();

    expect(
      pip,
      matches(RegExp(
        r'requested = true\s*MainActivity\.refreshPip\(\)[\s\S]*?context\.startActivity\(',
      )),
    );
  });

  test('the PiP video window lives in its own task', () {
    final start = manifest.indexOf('android:name=".PipVideoActivity"');
    expect(start, isNonNegative);
    final end = manifest.indexOf('/>', start);
    final block = manifest.substring(start, end);

    expect(block, contains('android:taskAffinity="com.elregann.chatme.pip"'));
    expect(block, contains('android:launchMode="singleTask"'));
    expect(block, contains('android:excludeFromRecents="true"'));
    expect(block, contains('android:supportsPictureInPicture="true"'));
    expect(
      block,
      contains('android:theme="@android:style/Theme.Translucent.NoTitleBar.Fullscreen"'),
    );
  });

  test('the PiP window opens without an activity animation', () {
    final pip = File(
      'android/app/src/main/kotlin/com/elregann/chatme/PipVideoActivity.kt',
    ).readAsStringSync();

    expect(pip.contains('ActivityOptions.makeCustomAnimation(context, 0, 0)'), isTrue);
    expect(pip.contains('context.startActivity(intent, noAnimation)'), isTrue);
  });

  test('expanding the PiP window opens the call screen without a window animation', () {
    final pip = File(
      'android/app/src/main/kotlin/com/elregann/chatme/PipVideoActivity.kt',
    ).readAsStringSync();

    // The expand handoff must not animate the task switch; the video is already
    // full screen and the Flutter side fades the controls in.
    expect(pip, contains('private fun expand()'));
    expect(pip, contains('ActivityOptions.makeCustomAnimation(this, 0, 0)'));
    expect(pip, contains('startActivity('));
    expect(pip, contains('putExtra("openCall", true)'));
    expect(pip, contains('finishAndRemoveTask()'));
    // Keep the Android 12 guard order: requested + refreshPip() happen before
    // the PiP activity is started (covered by the other test), and the expand
    // still goes through the delayed pip-mode change handler.
    expect(pip, contains('postDelayed('));
  });

  test('opening the call from a PiP expand is marked for the Flutter side', () {
    final activity = File(
      'android/app/src/main/kotlin/com/elregann/chatme/MainActivity.kt',
    ).readAsStringSync();

    // A PiP expand carries a flag so Dart can skip the route animation and
    // fade the controls in; a normal ongoing-call open stays unflagged.
    expect(activity, contains('invokeMethod("openActiveCall", true)'));
  });
}
