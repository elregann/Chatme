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
}
