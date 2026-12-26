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
      'lib/tab_calls.dart',
      'lib/tab_contact.dart',
      'lib/tab_profile.dart',
    ]) {
      final source = File(file).readAsStringSync();
      expect(source.contains('ChatmeNavInset.of(context)'), isTrue, reason: file);
    }
  });

  test('tabs run Chats, Calls, Contacts, Me and Discovery is not one', () {
    final pages = main.indexOf('PageView(');
    final chats = main.indexOf('ChatsScreen(', pages);
    final calls = main.indexOf('CallsScreen(', pages);
    final contacts = main.indexOf('ContactsScreen(', pages);
    final me = main.indexOf('ProfileScreen(', pages);
    expect(pages, greaterThan(0));
    expect(chats < calls && calls < contacts && contacts < me, isTrue);
    expect(main.contains('DiscoveryScreen'), isFalse);

    final start = main.indexOf('Widget _buildCapsule(');
    final end = main.indexOf('Widget _buildMeIcon()');
    final nav = main.substring(start, end);
    final labels = RegExp(r"label: '(\w+)'")
        .allMatches(nav)
        .map((m) => m.group(1))
        .toList();
    expect(labels, ['Chats', 'Calls', 'Contacts', 'Me']);
    expect(nav.contains("label: 'Discovery'"), isFalse);
  });

  test('the Calls icon carries a numbered badge that clears on tab changes', () {
    expect(main.contains('CountBadgeIcon(icon: Icons.phone_outlined'), isTrue);
    expect(main.contains('static const int _callsIndex = 1;'), isTrue);
    expect(
      RegExp(r'_selectedIndex == _callsIndex\s*\? 0').hasMatch(main),
      isTrue,
    );
    expect(main.contains('onPageChanged: _selectTab,'), isTrue);
    expect(
      main.contains('index == _callsIndex || _selectedIndex == _callsIndex'),
      isTrue,
    );
    expect(main.contains('MissedCallsSeen.settingsKey'), isTrue);
  });

  test('Discovery lives in the Me menu', () {
    final profile = File('lib/tab_profile.dart').readAsStringSync();
    expect(profile.contains("title: 'Discovery'"), isTrue);
    expect(profile.contains('const DiscoveryScreen()'), isTrue);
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
