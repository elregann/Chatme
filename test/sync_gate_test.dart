import 'dart:io';

import 'package:chatme/core/utils/sync_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('chatme_sync_gate_test');
    Hive.init(tempDir.path);
    await Hive.openBox('settings');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  setUp(() {
    SyncGate.resetForTest();
  });

  test('start opens the gate and widens the window', () {
    expect(SyncGate.isActive, isFalse);
    expect(SyncGate.useFreshWindow, isFalse);

    SyncGate.start('restore');

    expect(SyncGate.isActive, isTrue);
    expect(SyncGate.useFreshWindow, isTrue);
    // Persisted so an app kill mid-sync can resume quietly.
    final box = Hive.box('settings');
    expect(box.get('initial_sync_started_at'), isNotNull);
    expect(box.get('initial_sync_fresh_window'), isTrue);
  });

  test('finish closes the gate and clears the persisted state', () {
    SyncGate.start('restore');
    SyncGate.finish('all relays sent EOSE');

    expect(SyncGate.isActive, isFalse);
    expect(SyncGate.useFreshWindow, isFalse);
    final box = Hive.box('settings');
    expect(box.get('initial_sync_started_at', defaultValue: 0), 0);
    expect(box.get('initial_sync_fresh_window', defaultValue: false), false);
  });

  test('finish is safe when the gate was never started', () {
    SyncGate.finish('nothing to do');
    expect(SyncGate.isActive, isFalse);
  });

  test('resumeIfPending picks up a recently interrupted sync', () {
    SyncGate.start('restore');

    // Simulate the app being killed: in-memory state is gone but the
    // persisted flag survives.
    SyncGate.resetForTest(keepPersisted: true);
    expect(SyncGate.isActive, isFalse);

    SyncGate.resumeIfPending();

    expect(SyncGate.isActive, isTrue);
    expect(SyncGate.useFreshWindow, isTrue);
  });

  test('resumeIfPending ignores a stale gate from long ago', () {
    final box = Hive.box('settings');
    // A gate older than the hard cap is dropped silently.
    box.put(
        'initial_sync_started_at',
        DateTime.now().millisecondsSinceEpoch -
            SyncGate.maxDurationMs -
            60 * 1000);
    box.put('initial_sync_fresh_window', true);

    SyncGate.resumeIfPending();

    expect(SyncGate.isActive, isFalse);
    expect(SyncGate.useFreshWindow, isFalse);
    expect(box.get('initial_sync_started_at', defaultValue: 0), 0);
  });

  test('remainingMs counts down from the persisted start', () {
    SyncGate.start('restore');
    expect(
      SyncGate.remainingMs,
      inInclusiveRange(
        SyncGate.maxDurationMs - 2000,
        SyncGate.maxDurationMs,
      ),
    );

    // A resumed gate must not get a fresh hard-cap window.
    final box = Hive.box('settings');
    box.put('initial_sync_started_at',
        DateTime.now().millisecondsSinceEpoch - 60 * 1000);
    expect(
      SyncGate.remainingMs,
      inInclusiveRange(
        SyncGate.maxDurationMs - 62000,
        SyncGate.maxDurationMs - 58000,
      ),
    );
  });

  test('remainingMs never goes below zero', () {
    final box = Hive.box('settings');
    box.put('initial_sync_started_at',
        DateTime.now().millisecondsSinceEpoch - SyncGate.maxDurationMs - 1000);
    expect(SyncGate.remainingMs, 0);
  });

  test('startedAtMs exposes the persisted start and survives a restart', () {
    expect(SyncGate.startedAtMs, 0);

    SyncGate.start('restore');
    final startedAt = SyncGate.startedAtMs;
    expect(startedAt, greaterThan(0));
    expect(
      startedAt,
      inInclusiveRange(
        DateTime.now().millisecondsSinceEpoch - 2000,
        DateTime.now().millisecondsSinceEpoch,
      ),
    );

    // Simulate an app kill: in-memory state is gone, the box keeps the start.
    SyncGate.resetForTest(keepPersisted: true);
    expect(SyncGate.startedAtMs, startedAt);
    SyncGate.resumeIfPending();
    expect(SyncGate.startedAtMs, startedAt);
  });

  test('isHistory separates restored backlog from a live message', () {
    expect(SyncGate.isHistory(2000), isFalse);

    SyncGate.start('restore');
    final startedAt = SyncGate.startedAtMs;

    expect(SyncGate.isHistory(startedAt - 1000), isTrue);
    expect(SyncGate.isHistory(startedAt), isTrue);
    expect(SyncGate.isHistory(startedAt + 1), isFalse);

    SyncGate.finish('done');
    expect(SyncGate.isHistory(startedAt - 1000), isFalse);
  });

  test('resumeIfPending does nothing without a persisted gate', () {
    SyncGate.resumeIfPending();
    expect(SyncGate.isActive, isFalse);
  });
}
