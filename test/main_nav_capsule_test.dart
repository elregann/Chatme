import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String main;

  setUp(() {
    main = File('lib/main.dart').readAsStringSync();
  });

  test('the main screen uses the floating capsule, not the Material bar', () {
    expect(main.contains('NavigationBar('), isFalse);
    expect(main.contains('NavigationDestination('), isFalse);
    expect(main.contains('bottomNavigationBar:'), isFalse);
    expect(main.contains('ChatmeNavCapsule('), isTrue);
    expect(main.contains('ChatmeNavInset('), isTrue);
  });

  test('the capsule hides while the keyboard is open', () {
    expect(RegExp(r'if \(!_keyboardOpen\) \.\.\.\[').hasMatch(main), isTrue);
    expect(main.contains('void didChangeMetrics()'), isTrue);
  });

  test('tapping the selected tab does not reselect or jump again', () {
    expect(main.contains('if (index == _selectedIndex) return;'), isTrue);
  });

  test('a dark scrim sits under the capsule and ignores pointers', () {
    expect(
      RegExp(
        r"IgnorePointer\(\s*child: DecoratedBox\(\s*key: const ValueKey\('chatme-nav-scrim'\)",
      ).hasMatch(main),
      isTrue,
    );
  });

  test('the Me avatar matches the nav icon size', () {
    expect(
      RegExp(r'radius: ChatmeNavCapsule\.iconSize / 2,').allMatches(main).length,
      2,
    );
  });

  test('nav icons stay white and never turn to the accent color', () {
    final start = main.indexOf('Widget _buildBottomNav()');
    final end = main.indexOf('Widget _buildMeIcon()');
    final nav = main.substring(start, end);
    expect(nav.contains('accentPrimary'), isFalse);
    expect(nav.contains('color: Colors.white'), isTrue);
  });

  test('every tab keeps its last item above the capsule', () {
    for (final file in [
      'lib/tab_chat.dart',
      'lib/tab_contact.dart',
      'lib/tab_discovery.dart',
      'lib/tab_profile.dart',
    ]) {
      final source = File(file).readAsStringSync();
      expect(source.contains('ChatmeNavInset.of(context)'), isTrue, reason: file);
    }
  });

  test('the add contact button rises above the capsule', () {
    final source = File('lib/tab_contact.dart').readAsStringSync();
    expect(
      RegExp(
        r'floatingActionButton: Padding\(\s*padding: EdgeInsets\.only\(\s*bottom: ChatmeNavInset\.fabLiftOf\(context\)',
      ).hasMatch(source),
      isTrue,
    );
  });
}
