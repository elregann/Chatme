// tab_contact.dart

import 'widgets/confirm_dialog.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'room_chat.dart';
import 'relay_manager.dart';
import 'package:flutter/services.dart';
import 'models/contact.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/debug_logger.dart';
import 'services/app_settings.dart';
import 'services/profile_meta_store.dart';
import 'ui/contacts/add_contact.dart';
import 'widgets/chatme_menu.dart';
import 'widgets/chatme_nav_capsule.dart';
import 'widgets/user_avatar.dart';
import 'widgets/chatme_search_bar.dart';
import 'package:remixicon/remixicon.dart';
import 'core/utils/shortcut_helper.dart';

class ContactsScreen extends StatefulWidget {
  final RelayManager relayManager;
  const ContactsScreen({super.key, required this.relayManager});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = "";

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _addContact() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (context) => const AddContactPage()),
    );
    // Ask the relays for the new contact's kind 0 so the profile page has a
    // name, picture and bio without waiting for the next launch.
    if (added == true) {
      widget.relayManager.refreshProfileSubscription();
    }
  }

  /// Re-subscribes to kind 0 profiles for every contact so stale names and
  /// avatars refresh without changing any local data.
  void _refreshProfiles() {
    widget.relayManager.refreshProfileSubscription();
  }

  Future<void> _deleteContact(Contact contact) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove contact?',
      message:
          '${contact.name} will be removed from your contacts. Chat history will remain.',
      confirmLabel: 'Remove',
    );

    if (confirmed) {
      final contactsBox = Hive.box<Contact>('contacts');

      // Check the directory for a registered Chatme username. A failed
      // request leaves a previously confirmed handle in place.
      var lookup = const DirectoryIdentityLookup.failed();
      try {
        lookup = await AppSettings.lookupDirectoryIdentity(contact.pubkey);
      } catch (_) {}

      final globalName = lookup.isFound ? lookup.name : null;
      final newName = globalName ?? '';
      contact.isSaved = false;
      contact.name = newName;
      // Removing a contact drops the local nickname, but a claimed global
      // ID is the peer's remote identity. Keep it only while the directory
      // still confirms it.
      if (lookup.isDefinitive) {
        contact.globalId = globalName;
      }

      if (contact.lastMessage.isNotEmpty || newName.isNotEmpty) {
        await contactsBox.put(contact.pubkey, contact);

        if (newName.isEmpty) {
          await ProfileMetaStore.forget(contact.pubkey);
          widget.relayManager.refreshProfileSubscription();
        }

        await ShortcutHelper.pushConversationShortcut(
          id: contact.pubkey,
          name: contact.displayName,
          avatarBytes: null,
        );
      } else {
        await contactsBox.delete(contact.pubkey);
      }
      DebugLogger.log('[Contact] Removed: ${contact.pubkey}', type: 'UI');
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _searchFocusNode.unfocus(),
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: 16,
          title: Text(
            'Contacts',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              color: Theme.of(context).iconTheme.color,
            ),
          ),
          actions: [
            ChatmeMenuButton<String>(
              icon: Icon(Icons.more_vert,
                  color: Theme.of(context).iconTheme.color),
              entries: const [
                ChatmeMenuEntry(
                  value: 'refresh_profiles',
                  label: 'Refresh profiles',
                ),
              ],
              onSelected: (value) {
                if (value == 'refresh_profiles') _refreshProfiles();
              },
            ),
          ],
          elevation: 0,
        ),
        body: Column(
          children: [
            ChatmeSearchBar(
              controller: _searchController,
              focusNode: _searchFocusNode,
              hintText: 'Search contacts',
              onChanged: (val) {
                setState(() => _searchQuery = val.toLowerCase());
              },
              onClear: () => setState(() => _searchQuery = ""),
            ),
            Expanded(
              child: ValueListenableBuilder<Box<Contact>>(
                valueListenable: Hive.box<Contact>('contacts').listenable(),
                builder: (context, box, _) {
                  // Local filter by search query
                  final contacts = box.values
                      .where((c) => c.isSaved == true)
                      .where((c) =>
                          _searchQuery.isEmpty ||
                          c.displayName.toLowerCase().contains(_searchQuery))
                      .toList();

                  contacts.sort((a, b) => a.displayName
                      .toLowerCase()
                      .compareTo(b.displayName.toLowerCase()));

                  if (contacts.isEmpty) {
                    return _searchQuery.isEmpty
                        ? _buildEmptyState()
                        : _buildNoResultState();
                  }

                  return ListView(
                    padding: EdgeInsets.only(
                      bottom: ChatmeNavInset.of(context),
                    ),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                        child: Text("MY CONTACTS",
                            style: TextStyle(
                                color: ChatmeColors.textMuted,
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                                letterSpacing: 1.2)),
                      ),
                      ...contacts.map((contact) => _buildContactTile(contact)),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        floatingActionButton: Padding(
          padding: EdgeInsets.only(
            bottom: ChatmeNavInset.fabLiftOf(context),
          ),
          child: Material(
            color: ChatmeColors.surfaceAction,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _addContact,
              child: const SizedBox(
                width: 56,
                height: 56,
                child: Icon(
                  Remix.user_add_fill,
                  size: 20,
                  color: ChatmeColors.accentPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContactTile(Contact contact) {
    return ListTile(
      leading: UserAvatar(
        pubkey: contact.pubkey,
        name: contact.displayName,
        relayManager: widget.relayManager,
      ),
      title: Text(contact.displayName),
      subtitle: Text(
        AppSettings.formatDisplayName(contact.pubkey),
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      ),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ChatDetailScreen(
              contact: contact,
              relayManager: widget.relayManager,
            ),
          ),
        );
      },
      onLongPress: () {
        HapticFeedback.heavyImpact();
        _deleteContact(contact);
      },
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Remix.contacts_line, size: 80, color: ChatmeColors.textSubtle),
          SizedBox(height: 20),
          Text('No saved contacts yet',
              style: TextStyle(color: ChatmeColors.textMuted)),
        ],
      ),
    );
  }

  Widget _buildNoResultState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search_off_rounded,
              size: 80, color: ChatmeColors.textSubtle),
          SizedBox(height: 20),
          Text('No results', style: TextStyle(color: ChatmeColors.textMuted)),
        ],
      ),
    );
  }
}
