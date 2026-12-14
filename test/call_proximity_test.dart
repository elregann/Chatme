import 'dart:io';

import 'package:chatme/calls/call_proximity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldUseProximityScreenOff', () {
    test('is on for a voice call held to the ear', () {
      expect(
        shouldUseProximityScreenOff(
          isWeb: false,
          isVideo: false,
          speakerOn: false,
        ),
        isTrue,
      );
    });

    test('is off while the speaker is on', () {
      expect(
        shouldUseProximityScreenOff(
          isWeb: false,
          isVideo: false,
          speakerOn: true,
        ),
        isFalse,
      );
    });

    test('is off for video calls and on the web', () {
      expect(
        shouldUseProximityScreenOff(
          isWeb: false,
          isVideo: true,
          speakerOn: false,
        ),
        isFalse,
      );
      expect(
        shouldUseProximityScreenOff(
          isWeb: true,
          isVideo: false,
          speakerOn: false,
        ),
        isFalse,
      );
    });
  });

  group('call screen proximity wiring', () {
    late String screen;

    setUp(() {
      screen = File('lib/call.dart').readAsStringSync();
    });

    test('the system turns the screen off instead of a Chatme overlay', () {
      expect(screen, contains('ProximitySensor.setProximityScreenOff(true)'));
      expect(screen, isNot(contains('_isNearProximity')));
      expect(screen, isNot(contains('SystemUiMode.leanBack')));
    });

    test('the speaker state decides whether the sensor is used', () {
      final getter = RegExp(
        r'bool get _wantsProximityScreenOff[\s\S]*?\);',
      ).firstMatch(screen)!.group(0)!;

      expect(getter, contains('shouldUseProximityScreenOff('));
      expect(getter, contains('speakerOn: _callManager.isSpeakerOn'));
      expect(getter, contains('isVideo: _isVideoSession'));
    });

    test('the screen off flag is set before the sensor is listened to', () {
      final apply = RegExp(
        r'Future<void> _applyProximity\(\)[\s\S]*?\r?\n  \}\r?\n',
      ).firstMatch(screen)!.group(0)!;

      final flag = apply.indexOf('setProximityScreenOff(true)');
      final listen = apply.indexOf('ProximitySensor.events.listen');
      expect(flag, greaterThan(-1));
      expect(listen, greaterThan(flag));
    });

    test('the sensor is re-evaluated when the speaker or call state changes', () {
      final speaker = RegExp(
        r'Future<void> _toggleSpeaker\(\)[\s\S]*?\r?\n  \}\r?\n',
      ).firstMatch(screen)!.group(0)!;
      final state = RegExp(
        r'void _onCallStateChanged\(CallState state\)[\s\S]*?\r?\n  \}\r?\n',
      ).firstMatch(screen)!.group(0)!;

      expect(speaker, contains('_syncProximity()'));
      expect(state, contains('_syncProximity()'));
    });

    test('closing the screen releases the sensor and the screen off lock', () {
      final stop = RegExp(
        r'void _stopProximity\(\)[\s\S]*?\r?\n  \}\r?\n',
      ).firstMatch(screen)!.group(0)!;
      final cleanup = RegExp(
        r'void _cleanupResources\(\)[\s\S]*?\r?\n  \}\r?\n',
      ).firstMatch(screen)!.group(0)!;

      expect(stop, contains('_proximityClosed = true'));
      expect(stop, contains('subscription.cancel()'));
      expect(stop, contains('setProximityScreenOff(false)'));
      expect(cleanup, contains('_stopProximity()'));
    });
  });
}
