// contact_profile.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:remixicon/remixicon.dart';
import '../../call_manager.dart';
import '../../calls/call_media_type.dart';
import '../../chat_manager.dart';
import '../../core/theme/chatme_card.dart';
import '../../core/theme/chatme_colors.dart';
import '../../core/utils/debug_logger.dart';
import '../../core/utils/key_utils.dart';
import '../../core/utils/shortcut_helper.dart';
import '../../core/utils/ui_utils.dart';
import '../../models/contact.dart';
import '../../relay_manager.dart';
import '../../room_chat.dart';
import '../../services/app_settings.dart';
import '../../services/chat_mute_store.dart';
import '../../services/chat_reply.dart';
import '../../services/profile_meta_store.dart';
import '../../widgets/chatme_menu.dart';
import '../../widgets/chatme_nav_capsule.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/mute_chat_dialog.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/profile_photo_viewer.dart';
import '../../widgets/media_history_grid.dart';
import '../../widgets/profile_bio.dart';
import '../../widgets/voice_history_list.dart';
import '../qr/qr_code_page.dart';

class ContactProfilePage extends StatelessWidget {
  final Contact contact;
  final RelayManager relayManager;

  const ContactProfilePage({
    super.key,
    required this.contact,
    required this.relayManager,
  });

  @override
  Widget build(BuildContext context) {
    final box = Hive.box<Contact>('contacts');
    return ValueListenableBuilder<Box<Contact>>(
      valueListenable: box.listenable(keys: [contact.pubkey]),
      builder: (context, box, _) =>
          _buildPage(context, box.get(contact.pubkey) ?? contact),
    );
  }

  void _openContactPhotoPreview(BuildContext context, Contact current) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfilePhotoViewer(
          pubkey: current.pubkey,
          name: AppSettings.getContactDisplayName(current),
          relayManager: relayManager,
        ),
      ),
    );
  }

  String _resolveUsername(Contact current) {
    final global = current.globalId?.trim() ?? '';
    if (global.isNotEmpty &&
        !Contact.isPlaceholderName(global, current.pubkey)) {
      return global.startsWith('@') ? global.substring(1) : global;
    }
    final fallback = AppSettings.getContactDisplayName(current).trim();
    return fallback.startsWith('@') ? fallback.substring(1) : fallback;
  }

  Future<void> _showSaveContactDialog(
      BuildContext context, Contact current) async {
    final contactsBox = Hive.box<Contact>('contacts');
    final targetContact = contactsBox.get(current.pubkey) ?? current;
    final nameController =
        TextEditingController(text: targetContact.isSaved ? targetContact.name : '');
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        void save() {
          final name = nameController.text.trim();
          if (name.isEmpty) return;
          targetContact.name = name;
          targetContact.savedAt = Contact.savedAtOnSave(
            wasSaved: targetContact.isSaved,
            current: targetContact.savedAt,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
          targetContact.isSaved = true;
          contactsBox.put(targetContact.pubkey, targetContact).then((_) async {
            await ShortcutHelper.pushConversationShortcut(
              id: targetContact.pubkey,
              name: targetContact.displayName,
              avatarBytes: null,
            );
            HapticFeedback.lightImpact();
            if (dialogContext.mounted) {
              Navigator.pop(dialogContext);
            }
          });
        }

        return AlertDialog(
          title: Text(targetContact.isSaved ? 'Rename contact' : 'Save contact'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => save(),
            decoration: const InputDecoration(
              hintText: 'Enter name',
              border: InputBorder.none,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            TextButton(onPressed: save, child: const Text('Save')),
          ],
        );
      },
    );
  }

  Future<void> _deleteContact(BuildContext context, Contact current) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove contact?',
      message:
          '${current.name} will be removed from your contacts. Chat history will remain.',
      confirmLabel: 'Remove',
    );

    if (!confirmed) return;

    final contactsBox = Hive.box<Contact>('contacts');
    var lookup = const DirectoryIdentityLookup.failed();
    try {
      lookup = await AppSettings.lookupDirectoryIdentity(current.pubkey);
    } catch (_) {}

    final globalName = lookup.isFound ? lookup.name : null;
    final newName = globalName ?? '';
    current.isSaved = false;
    current.name = newName;
    if (lookup.isDefinitive) {
      current.globalId = globalName;
    }

    if (current.lastMessage.isNotEmpty || newName.isNotEmpty) {
      await contactsBox.put(current.pubkey, current);

      if (newName.isEmpty) {
        await ProfileMetaStore.forget(current.pubkey);
        relayManager.refreshProfileSubscription();
      }

      await ShortcutHelper.pushConversationShortcut(
        id: current.pubkey,
        name: current.displayName,
        avatarBytes: null,
      );
    } else {
      await contactsBox.delete(current.pubkey);
    }
    DebugLogger.log('[Contact] Removed: ${current.pubkey}', type: 'UI');
  }

  void _openRoomChat(BuildContext context, Contact current) {
    if (ChatScreenRegistry.find(current.pubkey) != null) {
      Navigator.pop(context);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(
          contact: current,
          relayManager: relayManager,
        ),
      ),
    );
  }

  /// Mirrors the Chats mute action: an already muted peer is unmuted directly,
  /// otherwise the same duration dialog is shown.
  Future<void> _handleMute(BuildContext context, String pubkey) async {
    if (ChatMuteStore.isMuted(pubkey, cleanupExpired: false)) {
      await ChatMuteStore.unmute(pubkey);
      return;
    }

    final choice = await showMuteChatDialog(context);
    if (choice == null) return;
    switch (choice) {
      case MuteDurationChoice.eightHours:
        await ChatMuteStore.muteFor(pubkey, const Duration(hours: 8));
      case MuteDurationChoice.oneWeek:
        await ChatMuteStore.muteFor(pubkey, const Duration(days: 7));
      case MuteDurationChoice.always:
        await ChatMuteStore.muteForever(pubkey);
    }
  }

  void _startCall(
    BuildContext context,
    Contact current, {
    CallMediaType mediaType = CallMediaType.voice,
  }) {
    HapticFeedback.lightImpact();
    CallManager.instance.startCallFlow(
      context: context,
      peerName: AppSettings.getContactDisplayName(current),
      peerPubkey: current.pubkey,
      relay: relayManager,
      peerColor: UIUtils.getAvatarColor(current.pubkey),
      mediaType: mediaType,
    );
  }

  Widget _buildPage(BuildContext context, Contact current) {
    const bgColor = ChatmeColors.backgroundPrimary;
    const cardColor = ChatmeColors.surfaceMenu;
    const borderColor = ChatmeColors.borderSubtle;
    const textSecondary = ChatmeColors.textSecondary;
    const textPrimary = ChatmeColors.textPrimary;
    final displayName = AppSettings.getContactDisplayName(current);
    final username = _resolveUsername(current);
    final nprofile =
        KeyUtils.toNprofile(current.pubkey, relays: RelayManager.dmInboxRelays);
    final npub = KeyUtils.toNpub(current.pubkey);

    const pillColor = ChatmeColors.accentPrimary;
    final tabBar = Container(
      height: 44,
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: borderColor, width: 0.5),
      ),
      child: TabBar(
        indicator: BoxDecoration(
          color: pillColor.withAlpha(30),
          borderRadius: BorderRadius.circular(19),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        indicatorPadding: const EdgeInsets.all(3),
        dividerColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        labelColor: pillColor,
        unselectedLabelColor: textSecondary,
        labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        unselectedLabelStyle:
            const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        tabs: const [
          Tab(text: 'Media'),
          Tab(text: 'Voice'),
        ],
      ),
    );

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: bgColor,
        appBar: AppBar(
          backgroundColor: bgColor,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_rounded,
                color: textPrimary, size: 18),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            ChatmeMenuButton<String>(
              icon: const Icon(Icons.more_vert, color: textPrimary),
              entries: [
                ChatmeMenuEntry(
                  value: 'save_rename',
                  label: current.isSaved ? 'Rename' : 'Save Contact',
                ),
                if (current.isSaved)
                  const ChatmeMenuEntry(
                    value: 'remove',
                    label: 'Remove contact',
                  ),
              ],
              onSelected: (value) {
                if (value == 'save_rename') {
                  _showSaveContactDialog(context, current);
                } else if (value == 'remove') {
                  _deleteContact(context, current);
                }
              },
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: () => _openContactPhotoPreview(context, current),
                      child: UserAvatar(
                        pubkey: current.pubkey,
                        name: displayName,
                        radius: 56,
                        relayManager: relayManager,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      displayName,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ProfileBioBuilder(pubkey: current.pubkey),
                    const SizedBox(height: 10),
                    ListenableBuilder(
                      listenable: ChatMuteStore.revision,
                      builder: (context, _) {
                        final isMuted = ChatMuteStore.isMuted(
                          current.pubkey,
                          cleanupExpired: false,
                        );
                        return Row(
                          children: [
                            Expanded(
                              child: _ContactActionButton(
                                icon: Remix.chat_3_line,
                                label: 'Message',
                                cardColor: cardColor,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                onTap: () => _openRoomChat(context, current),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _ContactActionButton(
                                icon: isMuted
                                    ? Icons.notifications_active
                                    : Icons.notifications_off,
                                label: 'Mute',
                                cardColor: cardColor,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                onTap: () => _handleMute(context, current.pubkey),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _ContactActionButton(
                                icon: Icons.phone_outlined,
                                label: 'Call',
                                cardColor: cardColor,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                onTap: () => _startCall(context, current),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _ContactActionButton(
                                icon: Icons.videocam_outlined,
                                label: 'Video',
                                cardColor: cardColor,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                onTap: () => _startCall(
                                  context,
                                  current,
                                  mediaType: CallMediaType.video,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _IdentityQrCard(
                      username: username,
                      cardColor: cardColor,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      onQrTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => QrCodePage(
                            pubkey: current.pubkey,
                            name: displayName,
                            relayManager: relayManager,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _CopyBox(
                            label: 'nprofile',
                            value: nprofile,
                            cardColor: cardColor,
                            borderColor: borderColor,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _CopyBox(
                            label: 'npub',
                            value: npub,
                            cardColor: cardColor,
                            borderColor: borderColor,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabBarDelegate(tabBar, bgColor),
            ),
          ],
          body: TabBarView(
            children: [
              kIsWeb
                  ? const _EmptyMedia(
                      icon: Icons.photo_library_outlined,
                      label: 'Photos are not available on web yet',
                      color: textSecondary,
                    )
                  : MediaHistoryGrid(
                      chatKey: ChatManager.instance.getChatKey(
                        AppSettings.instance.myPubkey,
                        current.pubkey,
                      ),
                      contact: current,
                      relayManager: relayManager,
                      empty: const _EmptyMedia(
                        icon: Icons.photo_library_outlined,
                        label: 'No shared images or videos yet',
                        color: textSecondary,
                      ),
                      placeholderColor: ChatmeColors.surfaceRaised,
                      iconColor: textSecondary,
                    ),
              kIsWeb
                  ? const _EmptyMedia(
                      icon: Icons.mic_none_rounded,
                      label: 'Voice notes are not available on web yet',
                      color: textSecondary,
                    )
                  : VoiceHistoryList(
                      chatKey: ChatManager.instance.getChatKey(
                        AppSettings.instance.myPubkey,
                        current.pubkey,
                      ),
                      contactName: displayName,
                      empty: const _EmptyMedia(
                        icon: Icons.mic_none_rounded,
                        label: 'No voice notes yet',
                        color: textSecondary,
                      ),
                      cardColor: cardColor,
                      borderColor: borderColor,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IdentityQrCard extends StatelessWidget {
  final String username;
  final Color cardColor;
  final Color borderColor;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onQrTap;

  const _IdentityQrCard({
    required this.username,
    required this.cardColor,
    required this.borderColor,
    required this.textPrimary,
    required this.textSecondary,
    required this.onQrTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(ChatmeCard.radius),
        border: Border.all(color: borderColor, width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '@$username',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: textPrimary,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'username',
                  style: TextStyle(
                    fontSize: 12,
                    color: textSecondary,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: onQrTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.qr_code_2_rounded,
                size: 24,
                color: textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContactActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color cardColor;
  final Color borderColor;
  final Color textPrimary;
  final VoidCallback onTap;

  const _ContactActionButton({
    required this.icon,
    required this.label,
    required this.cardColor,
    required this.borderColor,
    required this.textPrimary,
    required this.onTap,
  });

  /// Icon-above-label metrics follow [ChatmeNavCapsule] so the action row reads
  /// as compactly as the bottom navigation, while keeping each box's own border.
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ChatmeCard.radius),
          ),
          overlayColor: const WidgetStatePropertyAll<Color?>(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          child: Container(
            height: ChatmeNavCapsule.height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(ChatmeCard.radius),
              border: Border.all(color: borderColor, width: 0.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: ChatmeNavCapsule.iconSize,
                  color: textPrimary,
                ),
                const SizedBox(height: ChatmeNavCapsule.labelGap),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: ChatmeNavCapsule.labelSize,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CopyBox extends StatelessWidget {
  final String label;
  final String value;
  final Color cardColor;
  final Color borderColor;
  final Color textPrimary;
  final Color textSecondary;

  const _CopyBox({
    required this.label,
    required this.value,
    required this.cardColor,
    required this.borderColor,
    required this.textPrimary,
    required this.textSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        Clipboard.setData(ClipboardData(text: value));
        HapticFeedback.lightImpact();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(ChatmeCard.radius),
          border: Border.all(color: borderColor, width: 0.5),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: textPrimary,
              ),
            ),
            Icon(Icons.copy_rounded, size: 15, color: textSecondary),
          ],
        ),
      ),
    );
  }
}

class _EmptyMedia extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _EmptyMedia(
      {required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: color.withAlpha(100)),
          const SizedBox(height: 12),
          Text(label, style: TextStyle(fontSize: 14, color: color)),
        ],
      ),
    );
  }
}

class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget tabBar;
  final Color color;

  _TabBarDelegate(this.tabBar, this.color);

  static const double _height = 52;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: color,
      alignment: Alignment.topCenter,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(_TabBarDelegate oldDelegate) {
    return oldDelegate.tabBar != tabBar || oldDelegate.color != color;
  }
}
