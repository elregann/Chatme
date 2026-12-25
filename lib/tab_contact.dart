// tab_contact.dart

import 'dart:io';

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
  static const String _sortSettingKey = 'contacts_sort_recent';

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = "";
  late bool _sortByRecent;

  @override
  void initState() {
    super.initState();
    _sortByRecent = Hive.isBoxOpen('settings') &&
        _readSortPreference(Hive.box('settings'));
  }

  /// Sort choice lives in a small sidecar file beside Hive's settings box so
  /// toggling it writes synchronously and survives app restarts.
  static File? _sortPreferenceFile(Box settingsBox) {
    final path = settingsBox.path;
    if (path == null || path.isEmpty) return null;
    return File('${File(path).parent.path}${Platform.pathSeparator}$_sortSettingKey');
  }

  static bool _readSortPreference(Box settingsBox) {
    try {
      final file = _sortPreferenceFile(settingsBox);
      return file != null &&
          file.existsSync() &&
          file.readAsStringSync().trim() == 'recent';
    } catch (_) {
      return false;
    }
  }

  static void _writeSortPreference(Box settingsBox, bool recent) {
    try {
      final file = _sortPreferenceFile(settingsBox);
      file?.writeAsStringSync(recent ? 'recent' : 'az');
    } catch (_) {}
  }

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
                  final contacts = _sortedContacts(box);

                  if (contacts.isEmpty) {
                    return _searchQuery.isEmpty
                        ? _buildEmptyState()
                        : _buildNoResultState();
                  }

                  return _buildContactList(context, contacts);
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

  List<Contact> _sortedContacts(Box<Contact> box) {
    final contacts = box.values
        .where((c) => c.isSaved == true)
        .where((c) =>
            _searchQuery.isEmpty ||
            c.displayName.toLowerCase().contains(_searchQuery))
        .toList();

    int byName(Contact a, Contact b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());

    if (_sortByRecent) {
      contacts.sort((a, b) {
        final bySaved = b.savedAt.compareTo(a.savedAt);
        if (bySaved != 0) return bySaved;
        final byChat = b.lastChatTime.compareTo(a.lastChatTime);
        return byChat != 0 ? byChat : byName(a, b);
      });
    } else {
      contacts.sort(byName);
    }
    return contacts;
  }

  Map<String, List<Contact>> _groupByLetter(List<Contact> contacts) {
    final groups = <String, List<Contact>>{};
    for (final contact in contacts) {
      final trimmed = contact.displayName.trim();
      final first = trimmed.isEmpty ? '#' : trimmed[0].toUpperCase();
      final code = first.codeUnitAt(0);
      final letter = code >= 65 && code <= 90 ? first : '#';
      groups.putIfAbsent(letter, () => []).add(contact);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == '#') return 1;
        if (b == '#') return -1;
        return a.compareTo(b);
      });
    final ordered = <String, List<Contact>>{};
    for (final key in keys) {
      ordered[key] = groups[key]!;
    }
    return ordered;
  }

  Widget _buildListHeader(int count) {
    const headerStyle = TextStyle(
      color: ChatmeColors.textMuted,
      fontWeight: FontWeight.bold,
      fontSize: 11,
      letterSpacing: 1.2,
    );
    // Single toggle, same font feel as the previous "Recent" label, no color
    // change on tap (like Show more/Show less).
    const toggleStyle = TextStyle(
      color: ChatmeColors.textMuted,
      fontWeight: FontWeight.bold,
      fontSize: 11,
      letterSpacing: 0.6,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        children: [
          const Text('MY CONTACTS', style: headerStyle),
          const SizedBox(width: 8),
          Text('$count',
              style: const TextStyle(
                color: ChatmeColors.textSubtle,
                fontWeight: FontWeight.bold,
                fontSize: 11,
              )),
          const Spacer(),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleSort,
            child: Text(_sortByRecent ? 'A–Z' : 'Recent', style: toggleStyle),
          ),
        ],
      ),
    );
  }

  void _toggleSort() {
    final next = !_sortByRecent;
    setState(() => _sortByRecent = next);
    if (Hive.isBoxOpen('settings')) {
      _writeSortPreference(Hive.box('settings'), next);
    }
  }

  Widget _buildLetterHeader(String letter) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(
        letter,
        key: ValueKey('contact-letter-$letter'),
        style: const TextStyle(
          color: ChatmeColors.accentStrong,
          fontWeight: FontWeight.bold,
          fontSize: 13,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildContactList(BuildContext context, List<Contact> contacts) {
    final grouped = !_sortByRecent && _searchQuery.isEmpty
        ? _groupByLetter(contacts)
        : <String, List<Contact>>{};

    final rows = <Widget>[_buildListHeader(contacts.length)];
    if (grouped.isEmpty) {
      for (final contact in contacts) {
        rows.add(_buildContactTile(contact));
      }
    } else {
      for (final entry in grouped.entries) {
        rows.add(_buildLetterHeader(entry.key));
        for (final contact in entry.value) {
          rows.add(_buildContactTile(contact));
        }
      }
    }

    return ListView(
      padding: EdgeInsets.only(bottom: ChatmeNavInset.of(context)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: rows,
    );
  }

  Widget _buildContactTile(Contact contact) {
    // Matches Chats row layout: avatar 26 + bold 16 name + 14 secondary subtitle.
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: UserAvatar(
        pubkey: contact.pubkey,
        name: contact.displayName,
        radius: 26,
        relayManager: widget.relayManager,
      ),
      title: Text(
        contact.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 16,
          color: Theme.of(context).iconTheme.color,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          AppSettings.formatDisplayName(contact.pubkey),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14,
            color: ChatmeColors.textSecondary,
          ),
        ),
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
