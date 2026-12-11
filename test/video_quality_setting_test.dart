import 'dart:io';

import 'package:chatme/calls/call_video_quality.dart';
import 'package:chatme/services/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_quality_test');
    Hive.init(tempDir.path);
    await Hive.openBox('settings');
  });

  tearDownAll(() async {
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  tearDown(() async {
    await AppSettings.instance.setVideoCallQuality(CallVideoQuality.auto);
  });

  test('a chosen quality is stored by its stable id', () async {
    await AppSettings.instance.setVideoCallQuality(CallVideoQuality.p720);

    expect(AppSettings.instance.videoCallQuality, CallVideoQuality.p720);
    expect(Hive.box('settings').get('call_video_quality'), '720p');
  });

  test('choosing the same quality again writes nothing', () async {
    final box = Hive.box('settings');
    await AppSettings.instance.setVideoCallQuality(CallVideoQuality.auto);
    await box.delete('call_video_quality');

    await AppSettings.instance.setVideoCallQuality(CallVideoQuality.auto);

    expect(box.containsKey('call_video_quality'), isFalse);
  });

  test('a stored id comes back as the same quality', () async {
    await AppSettings.instance.setVideoCallQuality(CallVideoQuality.p360);
    final stored = Hive.box('settings').get('call_video_quality');

    expect(CallVideoQuality.fromId(stored), CallVideoQuality.p360);
  });
}
