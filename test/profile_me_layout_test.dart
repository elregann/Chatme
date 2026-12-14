import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/tab_profile.dart').readAsStringSync();

  test('menu rows follow the agreed order', () {
    const titles = [
      'Profile',
      'Relays',
      'File servers',
      'Video quality',
      'Privacy',
      'Recovery Phrase',
      'Security Vault',
      'Key Converter',
      'How to chat',
      'Privacy Policy',
      'Licenses',
      'Version',
    ];

    var last = -1;
    for (final title in titles) {
      final at = source.indexOf("title: '$title',");
      expect(at, greaterThan(last), reason: '$title is missing or out of order');
      last = at;
    }
  });

  test('the Me page has no uppercase section titles', () {
    expect(source.contains('_buildSectionTitle'), isFalse);
    expect(source.contains('toUpperCase'), isFalse);
  });

  test('the privacy switches live on their own page', () {
    expect(source.contains('SwitchListTile'), isFalse);
    expect(source.contains('link_previews_enabled'), isFalse);
    expect(source.contains('read_receipts_enabled'), isFalse);
    expect(source.contains('save_to_gallery'), isFalse);
    expect(
      RegExp(r"title:\s*'Privacy',[\s\S]*?const PrivacyPage\(\)")
          .hasMatch(source),
      isTrue,
    );
  });

  test('How to chat opens its own page', () {
    expect(
      RegExp(r"title:\s*'How to chat',[\s\S]*?const HowToChatPage\(\)")
          .hasMatch(source),
      isTrue,
    );
    expect(source.contains('_buildGuideStep'), isFalse);
  });

  test('the npub is a short pill that copies the full key', () {
    expect(source.contains('_buildNpubPill'), isTrue);
    expect(source.contains('StadiumBorder'), isTrue);
    expect(
      RegExp(r'Clipboard\.setData\(ClipboardData\(text:\s*npub\)\)')
          .hasMatch(source),
      isTrue,
    );
  });

  test('the npub pill uses the app wide short format', () {
    expect(source.contains('AppSettings.formatDisplayName(pubkey)'), isTrue);
    expect(source.contains('npub.substring'), isFalse);
  });

  test('the Profile row shows no handle and Privacy uses a shield', () {
    expect(
      RegExp(r"title:\s*'Profile',\s*onTap:\s*_openGlobalId")
          .hasMatch(source),
      isTrue,
    );
    expect(source.contains('Claim your ID'), isFalse);
    expect(source.contains('Icons.shield_outlined'), isTrue);
    expect(source.contains('Icons.lock_outline_rounded'), isFalse);
  });

  test('the video quality setting still refreshes the page', () {
    expect(source.contains("'call_video_quality'"), isTrue);
  });
}
