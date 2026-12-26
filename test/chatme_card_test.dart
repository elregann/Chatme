import 'dart:io';

import 'package:chatme/core/theme/chatme_buttons.dart';
import 'package:chatme/core/theme/chatme_card.dart';
import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/core/theme/chatme_field.dart';
import 'package:chatme/widgets/profile_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

int _count(String source, String needle) => needle.allMatches(source).length;

void main() {
  test('cards share one radius constant', () {
    expect(ChatmeCard.radius, 20);
  });

  testWidgets('the Me menu card uses the shared radius', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ProfileMenuCard(
            children: [ProfileMenuTile(icon: Icons.add, title: 'Row')],
          ),
        ),
      ),
    );

    final card = tester.widget<Card>(find.byType(Card));
    expect(
      card.shape,
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ChatmeCard.radius),
        side: const BorderSide(color: ChatmeColors.borderSubtle, width: 0.5),
      ),
    );
  });

  test('every card wrapper reads the constant instead of a literal', () {
    const cardFiles = [
      'lib/widgets/profile_menu.dart',
      'lib/ui/profile/privacy_page.dart',
      'lib/ui/profile/how_to_chat_page.dart',
      'lib/ui/profile/video_call_quality_page.dart',
      'lib/ui/profile/security_vault.dart',
      'lib/ui/profile/recovery_phrase.dart',
      'lib/widgets/voice_history_list.dart',
      'lib/widgets/editable_server_list.dart',
      'lib/widgets/suggested_server_list.dart',
      'lib/widgets/chatme_notice.dart',
      'lib/ui/auth/create_account_page.dart',
      'lib/ui/contacts/contact_profile.dart',
    ];
    for (final path in cardFiles) {
      final source = _read(path);
      expect(source.contains('ChatmeCard.radius'), isTrue, reason: path);
      expect(source.contains('BorderRadius.circular(12)'), isFalse,
          reason: path);
      expect(source.contains('BorderRadius.circular(14)'), isFalse,
          reason: path);
    }
  });

  test('input boxes share the field radius and buttons the button radius', () {
    expect(ChatmeField.radius, ChatmeCard.radius);
    expect(ChatmeButtonStyles.radius, ChatmeCard.radius);

    final addContact = _read('lib/ui/contacts/add_contact.dart');
    expect(_count(addContact, 'ChatmeField.radius'), 10);
    expect(addContact.contains('BorderRadius.circular(12)'), isFalse);

    final restore = _read('lib/ui/auth/restore_identity_page.dart');
    expect(_count(restore, 'ChatmeField.radius'), 1);
    expect(restore.contains('BorderRadius.circular(12)'), isFalse);

    final globalId = _read('lib/ui/profile/global_id.dart');
    expect(_count(globalId, 'ChatmeCard.radius'), 1);
    expect(_count(globalId, 'ChatmeField.radius'), 2);
    expect(globalId.contains('BorderRadius.circular(12)'), isFalse);

    final converter = _read('lib/ui/profile/key_converter.dart');
    expect(_count(converter, 'ChatmeCard.radius'), 2);
    expect(_count(converter, 'ChatmeField.radius'), 2);
    expect(converter.contains('BorderRadius.circular(12)'), isFalse);

    final me = _read('lib/tab_profile.dart');
    expect(_count(me, 'ChatmeButtonStyles.radius'), 2);
    expect(me.contains('BorderRadius.circular(12)'), isFalse);
  });

  test('chat bubbles and chips keep their own radius', () {
    expect(
      _read('lib/widgets/image_bubble.dart')
          .contains('BorderRadius.circular(12)'),
      isTrue,
    );
    expect(
      _read('lib/widgets/message_bubble.dart')
          .contains('BorderRadius.circular(12)'),
      isTrue,
    );
  });
}
