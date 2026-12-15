import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/story/story_viewer_page.dart').readAsStringSync();
  final call = File('lib/calls/video_call_view.dart').readAsStringSync();

  test('a dark top scrim sits behind the header and the progress bars', () {
    final media = source.indexOf('StoryViewerGestures(');
    final scrim = source.indexOf('StoryViewerPage.topScrimKey');
    final header = source.indexOf('AppBar(');

    expect(scrim, greaterThan(media));
    expect(scrim, lessThan(header));
  });

  test('a dark bottom scrim shows only behind a caption that is visible', () {
    expect(
      RegExp(r'if \(story\.caption\.isNotEmpty && !_viewersOpen\)\s*Positioned\.fill\(\s*child:\s*IgnorePointer\(\s*child:\s*DecoratedBox\(\s*key:\s*StoryViewerPage\.bottomScrimKey')
          .hasMatch(source),
      isTrue,
    );
  });

  test('the top scrim lets touches through to the story gestures', () {
    expect(
      RegExp(r'IgnorePointer\(\s*child:\s*DecoratedBox\(\s*key:\s*StoryViewerPage\.topScrimKey')
          .hasMatch(source),
      isTrue,
    );
  });

  test('the scrim is equally light at the top and bottom and spaced like the video call screen',
      () {
        expect(
          'Colors.black.withAlpha(170)'.allMatches(source).length,
          greaterThanOrEqualTo(2),
        );
    expect(call.contains('Colors.black.withAlpha(170)'), isTrue);
    expect(call.contains('Colors.black.withAlpha(180)'), isTrue);
    expect(
      RegExp(r'EdgeInsets\.only\(bottom:\s*24\)').hasMatch(source),
      isTrue,
    );
    expect(
      RegExp(r'EdgeInsets\.fromLTRB\(16,\s*40,\s*16,\s*24\)').hasMatch(source),
      isTrue,
    );
  });

  test('the caption keeps the full width so it stays centered', () {
    expect(
      RegExp(r'bottom:\s*0,\s*child:\s*Stack\(\s*fit:\s*StackFit\.passthrough')
          .hasMatch(source),
      isTrue,
    );
  });
}
