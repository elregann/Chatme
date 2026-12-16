import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String source;

  setUp(() {
    source = File('lib/room_chat.dart').readAsStringSync();
  });

  test('chat room uses a floating header instead of an app bar', () {
    expect(source.contains('appBar: AppBar('), isFalse);
    expect(source.contains("ValueKey('chat-header-back')"), isTrue);
    expect(source.contains("ValueKey('chat-header-profile')"), isTrue);
    expect(source.contains("ValueKey('chat-header-calls')"), isTrue);
  });

  test('floating header keeps profile tap and separate call actions', () {
    // Profile capsule opens contact profile.
    expect(source.contains('ContactProfilePage('), isTrue);

    // Both call actions remain separate inside the calls capsule.
    expect(source.contains("ValueKey('chat-header-video-call')"), isTrue);
    expect(source.contains("ValueKey('chat-header-voice-call')"), isTrue);
    expect(source.contains('mediaType: CallMediaType.video'), isTrue);
  });

  test('message list reserves top space for the floating header', () {
    expect(source.contains('final topOverlayInset ='), isTrue);
    expect(source.contains('_listEdgeGap + topOverlayInset'), isTrue);
  });

  test('top and bottom scrims use the shared alpha and ignore pointers', () {
    expect(source.contains('const int _chatScrimAlpha = 180;'), isTrue);
    expect(
      RegExp(r"IgnorePointer\(\s*child: DecoratedBox\(\s*key: const ValueKey\('chat-top-scrim'\)")
          .hasMatch(source),
      isTrue,
    );
    expect(
      RegExp(r"IgnorePointer\(\s*child: DecoratedBox\(\s*key: const ValueKey\('chat-bottom-scrim'\)")
          .hasMatch(source),
      isTrue,
    );
  });

  test('header pieces and the input bar use the shared glass edge', () {
    expect(
      RegExp(r'ChatmeGlassEdge\(').allMatches(source).length,
      3,
    );
  });
}
