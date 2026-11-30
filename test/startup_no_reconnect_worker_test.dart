import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('startup does not register the no-op reconnect worker', () {
    final mainSource = File('lib/main.dart').readAsStringSync();

    expect(mainSource.contains('services/background_service.dart'), isFalse);
    expect(mainSource.contains('BackgroundService'), isFalse);
    expect(mainSource.contains('registerReconnectTask'), isFalse);
    expect(File('lib/services/background_service.dart').existsSync(), isFalse);
  });

  test('startup does not depend on the workmanager plugin', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final lock = File('pubspec.lock').readAsStringSync();
    final macosRegistrant = File(
      'macos/Flutter/GeneratedPluginRegistrant.swift',
    ).readAsStringSync();

    expect(RegExp(r'^\s*workmanager:', multiLine: true).hasMatch(pubspec), isFalse);
    expect(lock.contains('workmanager'), isFalse);
    expect(macosRegistrant.contains('WorkmanagerPlugin'), isFalse);
  });
}
