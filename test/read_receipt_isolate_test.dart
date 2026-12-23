import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sending a read receipt wraps off the UI isolate', () {
    final source = File('lib/relay_manager.dart').readAsStringSync();
    final start = source.indexOf('Future<void> sendReceipt(');
    final end = source.indexOf('Future<void> sendStoryViewReceipt(');
    expect(start, greaterThan(-1));
    expect(end, greaterThan(start));

    final body = source.substring(start, end);
    expect(body.contains('Nip17Isolate.wrap('), isTrue);
    expect(body.replaceAll('Nip17Isolate.wrap(', '').contains('Nip17.wrap('), isFalse);
  });
}