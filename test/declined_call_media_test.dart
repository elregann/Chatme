
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a call declined from the notification keeps its media type', () {
    final source = File('lib/main.dart').readAsStringSync();

    expect(
      RegExp(r'peekIncomingCallMedia\(\s*d\.key,\s*nowMs: d\.value')
          .hasMatch(source),
      isTrue,
    );
    expect(
      RegExp(r"_saveCallRecord\(\s*d\.key,\s*d\.value,\s*'incoming',\s*mediaType:")
          .hasMatch(source),
      isTrue,
    );
  });
}