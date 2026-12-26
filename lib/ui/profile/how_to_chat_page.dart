// how_to_chat_page.dart

import 'package:flutter/material.dart';

import '../../core/theme/chatme_card.dart';
import '../../core/theme/chatme_colors.dart';

/// One expandable topic on the How to chat page.
class HowToChatSection {
  final String title;
  final List<String> paragraphs;
  final List<String> bullets;

  const HowToChatSection({
    required this.title,
    this.paragraphs = const [],
    this.bullets = const [],
  });
}

/// The in-app guide. Features come first, settings and safety last, so a new
/// user can open one topic on the slowest screen without scrolling far.
class HowToChatContent {
  HowToChatContent._();

  static const String intro =
      'Chatme is a private messenger built on Nostr. Here is a short guide to '
      'the features you will use most. Tap a topic to open it.';

  static const List<HowToChatSection> sections = [
    HowToChatSection(
      title: 'Start a chat',
      paragraphs: [
        'Set your name and photo on the Me page so people can recognize you.',
        'Claim a username@chatme handle or share your npub. People can find '
            'you with your Global ID, your public key, or your QR code.',
        'Open Contacts to search for a name or paste a key, then add the '
            'person and open the chat.',
      ],
    ),
    HowToChatSection(
      title: 'Messages and media',
      paragraphs: [
        'Send text, photos, videos, and voice notes. Chatme encrypts them on '
            'your device before they are sent, so relays cannot read them.',
        'Long press a message to react, reply, copy, or delete it for yourself.',
      ],
      bullets: [
        'Read receipts are on by default. Turn them off in Me > Privacy if '
            'you prefer.',
        'Link previews are off by default. Turn them on in Me > Privacy to '
            'see previews of shared links.',
      ],
    ),
    HowToChatSection(
      title: 'Voice and video calls',
      paragraphs: [
        'Start a voice or video call from the chat header. Calls are '
            'encrypted and connect directly when your network allows.',
        'The picture in picture window keeps the call visible while you '
            'browse other chats.',
      ],
      bullets: [
        'Open Me > Video quality to pick a lighter or sharper video mode.',
        'Finished and missed calls stay in the Calls tab on this device.',
      ],
    ),
    HowToChatSection(
      title: 'Stories',
      paragraphs: [
        'Pull down on the Chats tab to open the story strip, then tap Your '
            'story.',
        'Share a photo or video with your saved Chatme contacts. Stories are '
            'encrypted and hidden from the app after 24 hours.',
        'Stories only work between people who have saved each other. If a '
            'friend has not saved you yet, you will not see their stories and '
            'they will not see yours.',
        'Open your story to see who viewed it. View receipts are best effort.',
      ],
    ),
    HowToChatSection(
      title: 'Your key and recovery',
      paragraphs: [
        'Your account is a Nostr keypair. The private key stays on this '
            'device and Chatme does not upload it.',
        'Open Recovery Phrase to view your 12 words. Write them down and keep '
            'them offline.',
      ],
      bullets: [
        'Security Vault shows both keys so you can back them up. Never share '
            'the private key.',
        'Key Converter changes keys between hex, npub, and nsec formats.',
      ],
    ),
    HowToChatSection(
      title: 'Privacy and data',
      paragraphs: [
        'Me > Privacy controls link previews, read receipts, and saving '
            'received photos to your gallery.',
        'Link previews and gallery saving are off by default. Read receipts '
            'are on by default.',
        'Signing out removes local data from this device. Copies already '
            'delivered to other devices or stored by relays and file servers '
            'are outside Chatme\'s control.',
      ],
    ),
  ];
}

/// A clean guide page with topics that open and close on tap.
class HowToChatPage extends StatelessWidget {
  const HowToChatPage({super.key});

  @visibleForTesting
  static Key sectionKey(String title) => Key('how-to-chat-section-$title');

  @override
  Widget build(BuildContext context) {
    const bgColor = ChatmeColors.backgroundPrimary;
    const textPrimary = ChatmeColors.textPrimary;
    const textSecondary = ChatmeColors.textSecondary;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: const Text(
          'How to chat',
          style: TextStyle(
              fontWeight: FontWeight.w500, fontSize: 16, color: textPrimary),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded,
              color: textPrimary, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            HowToChatContent.intro,
            style: TextStyle(
              fontSize: 14,
              height: 1.6,
              color: textSecondary,
            ),
          ),
          const SizedBox(height: 24),
          for (var i = 0; i < HowToChatContent.sections.length; i++) ...[
            _SectionCard(
              key: sectionKey(HowToChatContent.sections[i].title),
              section: HowToChatContent.sections[i],
            ),
            if (i < HowToChatContent.sections.length - 1)
              const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _SectionCard extends StatefulWidget {
  final HowToChatSection section;

  const _SectionCard({super.key, required this.section});

  @override
  State<_SectionCard> createState() => _SectionCardState();
}

class _SectionCardState extends State<_SectionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    const textPrimary = ChatmeColors.textPrimary;
    const textSecondary = ChatmeColors.textSecondary;

    return Card(
      elevation: 0,
      color: ChatmeColors.surfaceMenu,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ChatmeCard.radius),
        side: const BorderSide(color: ChatmeColors.borderSubtle, width: 0.5),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.section.title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final paragraph in widget.section.paragraphs)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              paragraph,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.6,
                                color: textSecondary,
                              ),
                            ),
                          ),
                        for (final bullet in widget.section.bullets)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.only(top: 9, right: 8),
                                  decoration: const BoxDecoration(
                                    color: textSecondary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    bullet,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      height: 1.6,
                                      color: textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
