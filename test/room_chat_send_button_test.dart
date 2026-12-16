import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String source;

  setUp(() {
    source = File('lib/room_chat.dart').readAsStringSync();
  });

  test('the send button never shows a spinner while a message is sent', () {
    expect(source.contains('CircularProgressIndicator'), isFalse);
  });

  test('the send button icon only depends on the text, not on sending', () {
    expect(
      RegExp(
        r'child: Icon\(\s*\(_hasText \|\| kIsWeb\) \? Icons\.send_rounded : Icons\.mic_rounded,',
      ).hasMatch(source),
      isTrue,
    );
  });

  test('the double tap guard on the send button is kept', () {
    expect(
      source.contains(
        'onTap: _isSending ? null : ((_hasText || kIsWeb) ? _sendMessage : _startRecording)',
      ),
      isTrue,
    );
  });
}
