import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String source;

  setUp(() {
    source = File('lib/room_chat.dart').readAsStringSync();
  });

  test('the video call icon is scaled without growing its button', () {
    expect(
      RegExp(
        r'Transform\.scale\(\s*scale: 30 / 24,\s*child: const Icon\(\s*Icons\.videocam_outlined,\s*color: headerTextColor,\s*\)',
      ).hasMatch(source),
      isTrue,
    );
    expect(source.contains('size: 30'), isFalse);
  });

  test('the header actions leave a gap after the last icon', () {
    expect(
      RegExp(
        r'Icons\.phone_outlined[\s\S]*?const SizedBox\(width: 8\),\s*\],\s*\),\s*body: LayoutBuilder',
      ).hasMatch(source),
      isTrue,
    );
  });
}
