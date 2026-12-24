// tab_contact.dart

import 'widgets/confirm_dialog.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'room_chat.dart';
import 'relay_manager.dart';
import 'package:flutter/services.dart';
import 'models/contact.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/debug_logger.dart';
import 'core/utils/key_utils.dart';
import 'services/app_settings.dart';
import 'services/chatme_toast.dart';
import 'services/global_people_search.dart';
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

  late final GlobalPeopleSearch _globalPeopleSearch;

  @override
  void initState() {
    super.initState();
    _globalPeopleSearch = GlobalPeopleSearch();
    _globalPeopleSearch.addListener(_onGlobalPeopleChanged);
  }

  void _onGlobalPeopleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _globalPeopleSearch.removeListener(_onGlobalPeopleChanged);
    _globalPeopleSearch.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _quickAddFromGlobal(Map<String, String> result) async {
    final name = result['username'] ?? '';
    final pubkey = result['pubkey'] ?? '';
    try {
      final contactsBox = Hive.box<Contact>('contacts');
      final normalizedPubkey = KeyUtils.normalizeToHex(pubkey);
      // Only a Chatme directory row may store a `name@chatme` handle. A NIP-50
      // result from another client has a profile name, not a Chatme username.
      final contact = Contact.fromSearchResult(
        pubkey: normalizedPubkey,
        name: name,
        source: result['source'] ?? 'Nostr',
      );
      await contactsBox.put(normalizedPubkey, contact);

      await ShortcutHelper.pushConversationShortcut(
        id: normalizedPubkey,
        name: contact.displayName,
        avatarBytes: null,
      );

      // Fetch the new contact's kind 0 (name, picture, bio) without waiting
      // for the next launch.
      widget.relayManager.refreshProfileSubscription();

      HapticFeedback.mediumImpact();

      if (mounted) {
        ChatmeToast.show('$name added to contacts');
        _searchController.clear();
        setState(() => _searchQuery = "");
      }
    } catch (e) {
      DebugLogger.log('[Contact] Quick add failed | $e', type: 'ERROR');
    }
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
              hintText: 'Search people',
              onChanged: (val) {
                setState(() => _searchQuery = val.toLowerCase());
                _globalPeopleSearch.schedule(_searchQuery);
              },
              onClear: () {
                setState(() => _searchQuery = "");
                _globalPeopleSearch.schedule('');
              },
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

                  if (contacts.isEmpty && _searchQuery.isEmpty) {
                    return _buildEmptyState();
                  }

                  return ListView(
                    padding: EdgeInsets.only(
                      bottom: ChatmeNavInset.of(context),
                    ),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      // Global search results: Chatme first, then Nostr.
                      if (_searchQuery.length >= 2) ...[
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                          child: Text("GLOBAL SEARCH",
                              style: TextStyle(
                                  color: ChatmeColors.textMuted,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                  letterSpacing: 1.2)),
                        ),
                        if (_globalPeopleSearch.isSearching && _globalPeopleSearch.results.isEmpty)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(12.0),
                              child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2)),
                            ),
                          )
                        else if (_globalPeopleSearch.results.isNotEmpty) ...[
                          ..._globalPeopleSearch.results.map((res) => ListTile(
                                leading: UserAvatar(
                                  pubkey: res['pubkey'] ?? '',
                                  name: res['username'],
                                  relayManager: widget.relayManager,
                                ),
                                title: Text(res['username'] ?? ''),
                                subtitle: Text(
                                  AppSettings.formatDisplayName(
                                      res['pubkey'] ?? ''),
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 11),
                                ),
                                trailing: IconButton(
                                  icon: Icon(Remix.user_add_line,
                                      color: Theme.of(context).iconTheme.color),
                                  onPressed: () {
                                    _quickAddFromGlobal(res);
                                  },
                                ),
                                onTap: () {
                                  _searchFocusNode.unfocus();

                                  final normalizedPubkey =
                                      KeyUtils.normalizeToHex(res['pubkey']!);
                                  final tempContact = Contact.fromSearchResult(
                                    pubkey: normalizedPubkey,
                                    name: res['username']!,
                                    source: res['source'] ?? 'Nostr',
                                    isSaved: false,
                                  );

                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => ChatDetailScreen(
                                        contact: tempContact,
                                        relayManager: widget.relayManager,
                                      ),
                                    ),
                                  );
                                },
                              )),
                          if (_globalPeopleSearch.isSearching)
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 1.5),
                                  ),
                                  SizedBox(width: 10),
                                  Text('Searching more relays...',
                                      style: TextStyle(
                                          color: ChatmeColors.textMuted,
                                          fontSize: 12)),
                                ],
                              ),
                            ),
                        ] else if (!_globalPeopleSearch.isSearching &&
                            _searchQuery.length > 1)
                          const Padding(
                            padding: EdgeInsets.all(16.0),
                            child: Text("No users found on Chatme or Nostr",
                                style: TextStyle(
                                    color: ChatmeColors.textMuted,
                                    fontSize: 13)),
                          )
                        else
                          const SizedBox.shrink(),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: Divider(height: 1, thickness: 0.1),
                        ),
                      ],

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
}
