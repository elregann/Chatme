import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String pip;

  setUp(() {
    pip = File(
      'android/app/src/main/kotlin/com/elregann/chatme/PipVideoActivity.kt',
    ).readAsStringSync();
  });

  test('leaving system PiP covers the window before the handoff delay', () {
    final handler = RegExp(
      r'override fun onPictureInPictureModeChanged[\s\S]*?\r?\n    \}\r?\n',
    ).firstMatch(pip)!.group(0)!;

    final cover = handler.indexOf('coverForExpand()');
    final delay = handler.indexOf('postDelayed(');
    expect(cover, greaterThan(-1));
    expect(delay, greaterThan(cover));
    expect(handler, contains('}, 50)'));
  });

  test('the cover hides the video and the label on a black background', () {
    final cover = RegExp(
      r'private fun coverForExpand\(\)\s*\{[\s\S]*?\r?\n    \}\r?\n',
    ).firstMatch(pip)!.group(0)!;

    expect(cover, contains('renderer.visibility'));
    expect(cover, contains('INVISIBLE'));
    expect(cover, contains('label.text = ""'));
    expect(cover, contains('root.setBackgroundColor(coverColor())'));
  });

  test('the expand handoff still opens the call without a window animation', () {
    final expand = RegExp(
      r'private fun expand\(\)\s*\{[\s\S]*?\r?\n    \}\r?\n',
    ).firstMatch(pip)!.group(0)!;

    expect(expand, contains('makeCustomAnimation(this, 0, 0)'));
    expect(expand, contains('putExtra("openCall", true)'));
    expect(expand, contains('finishAndRemoveTask()'));
  });

  test('the entry fade is slower than the regular chrome fade and resets', () {
    final view = File('lib/calls/video_call_view.dart').readAsStringSync();

    expect(view, contains('_chromeFadeDuration = Duration(milliseconds: 220)'));
    expect(view, contains('_entryFadeDuration = Duration(milliseconds: 450)'));
    expect(view, contains('_chromeFade = _entryFadeDuration;'));
    expect(view, contains('onEnd: _onChromeFadeEnd'));
    expect(
      RegExp(r'void _onChromeFadeEnd\(\)[\s\S]*?_chromeFade = _chromeFadeDuration')
          .hasMatch(view),
      isTrue,
    );
  });
}
