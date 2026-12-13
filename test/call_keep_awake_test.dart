import 'package:chatme/calls/call_keep_awake.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<bool> calls;

  setUp(() {
    CallKeepAwake.reset();
    calls = <bool>[];
    CallKeepAwake.toggle = (enable) async => calls.add(enable);
  });

  tearDown(CallKeepAwake.reset);

  test('the first hold turns the lock on and the last release turns it off',
      () {
    CallKeepAwake.hold();
    CallKeepAwake.hold();
    expect(calls, [true]);

    CallKeepAwake.release();
    expect(calls, [true]);

    CallKeepAwake.release();
    expect(calls, [true, false]);
  });

  test('a release without a hold does nothing', () {
    CallKeepAwake.release();
    expect(calls, isEmpty);
  });

  test('a platform failure never throws into the call', () async {
    CallKeepAwake.toggle = (enable) async => throw StateError('no platform');
    CallKeepAwake.hold();
    CallKeepAwake.release();
    await Future<void>.delayed(Duration.zero);

    CallKeepAwake.toggle = (enable) => throw StateError('no platform');
    CallKeepAwake.hold();
    CallKeepAwake.release();
  });
}
