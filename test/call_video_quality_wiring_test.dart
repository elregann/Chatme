import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the call manager passes the saved video quality to the camera', () {
    final source = File('lib/call_manager.dart').readAsStringSync();

    expect(
      source,
      matches(RegExp(
        r'callMediaConstraints\(\s*useVideo \? CallMediaType\.video : CallMediaType\.voice,\s*web: kIsWeb,\s*quality: AppSettings\.instance\.videoCallQuality,',
      )),
    );
  });

  test('the profile tab rebuilds when the video quality changes', () {
    final source = File('lib/tab_profile.dart').readAsStringSync();

    expect(source.contains("'call_video_quality'"), isTrue);
  });

  test('the native camera path uses plain numbers, not nested ideal values', () {
    final source = File('lib/calls/call_media_constraints.dart').readAsStringSync();
    final start = source.indexOf(': <String, dynamic>{');
    final end = source.indexOf("'video': video");
    expect(start, isNonNegative);
    expect(end, greaterThan(start));
    final native = source.substring(start, end);

    expect(native.contains('ideal'), isFalse);
    expect(native.contains("'width': quality.width"), isTrue);
  });
}
