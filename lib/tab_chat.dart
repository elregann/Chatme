// tab_chat.dart

import 'widgets/confirm_dialog.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:remixicon/remixicon.dart';
import 'room_chat.dart';
import 'relay_manager.dart';
import 'chat_manager.dart';
import 'call_overlay.dart';
import 'call_manager.dart';
import 'calls/call_bubble_payload.dart';
import 'calls/call_call_icon.dart';
import 'package:flutter/services.dart';
import 'services/app_settings.dart';
import 'services/chat_drafts.dart';
import 'services/chatme_toast.dart';
import 'services/chat_mute_store.dart';
import 'services/chat_pin_store.dart';
import 'services/global_people_search.dart';
import 'story/story_manager.dart';
import 'story/story_prepare_page.dart';
import 'story/story_strip.dart';
import 'story/story_viewer_page.dart';
import 'package:image_picker/image_picker.dart';
import 'models/contact.dart';
import 'models/chat_message.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/time_utils.dart';
import 'core/utils/duration_utils.dart';
import 'core/utils/debug_logger.dart';
import 'core/utils/key_utils.dart';
import 'widgets/user_avatar.dart';
import 'widgets/chatme_search_bar.dart';
import 'widgets/chatme_menu.dart';
import 'widgets/chatme_nav_capsule.dart';
import 'widgets/mute_chat_dialog.dart';
import 'ui/contacts/contact_profile.dart';

/// Marks every unread chat read with the same recipe as opening a room: one
/// batched local status write per chat, receipts only for the newest few
/// messages, then the badge and notification are cleared.
Future<void> markAllChatsAsRead(RelayManager relayManager) async {
  final peers = Hive.box<Contact>('contacts')
      .values
      .where((contact) => contact.unreadCount > 0)
      .map((contact) => contact.pubkey)
      .toList();

  for (final peer in peers) {
    try {
      final toAck =
          await ChatManager.instance.markIncomingAsRead(peerPubkey: peer);
      for (final id in toAck) {
        try {
          await relayManager.sendReceipt(id, peer, 'read');
        } catch (e) {
          DebugLogger.log('[Chat] mark-all-read receipt failed | $e',
              type: 'ERROR');
        }
      }
      await ChatManager.instance.clearUnreadCount(peer);
    } catch (e) {
      DebugLogger.log('[Chat] mark-all-read failed | $e', type: 'ERROR');
    }
  }
}

class ChatsScreen extends StatefulWidget {
  final RelayManager relayManager;
  final GlobalPeopleSearch? globalPeopleSearch;

  const ChatsScreen({
    super.key,
    required this.relayManager,
    this.globalPeopleSearch,
  });

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _chatScrollController = ScrollController();
  String _searchQuery = "";
  final Set<String> _selectedPubkeys = <String>{};
  bool _isMarkingAllRead = false;
  late final GlobalPeopleSearch _globalPeopleSearch;
  late final bool _ownsGlobalPeopleSearch;
  bool _showAllGlobalPeople = false;
  bool _isPreparingStory = false;
  bool _isPostingStory = false;
  bool _storyStripRevealed = false;
  double? _storyPullStartY;
  double _storyPullDistance = 0;
  bool _storyPullHapticFired = false;

  static const double _storyPullThreshold = 56;

  @override
  void initState() {
    super.initState();
    widget.relayManager.onMessageReceived = () {
      if (mounted) setState(() {});
    };

    widget.relayManager.onMessageDelivered = (eventId) {
      if (mounted) setState(() {});
    };

    StoryManager.instance.revision.addListener(_onStoryRevisionChanged);
    ChatMuteStore.revision.addListener(_onMuteRevisionChanged);
    ChatPinStore.revision.addListener(_onMuteRevisionChanged);
    _ownsGlobalPeopleSearch = widget.globalPeopleSearch == null;
    _globalPeopleSearch = widget.globalPeopleSearch ?? GlobalPeopleSearch();
    _globalPeopleSearch.addListener(_onGlobalPeopleChanged);
  }

  void _onGlobalPeopleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    StoryManager.instance.revision.removeListener(_onStoryRevisionChanged);
    ChatMuteStore.revision.removeListener(_onMuteRevisionChanged);
    ChatPinStore.revision.removeListener(_onMuteRevisionChanged);
    _globalPeopleSearch.removeListener(_onGlobalPeopleChanged);
    if (_ownsGlobalPeopleSearch) _globalPeopleSearch.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _chatScrollController.dispose();
    super.dispose();
  }

  void _onStoryRevisionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onMuteRevisionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  bool get _hasActiveStories => Hive.isBoxOpen('stories') &&
      StoryManager.instance.activeStories().isNotEmpty;

  bool get _storyStripVisible => _storyStripRevealed || _hasActiveStories;

  bool get _canRevealStoryStrip => !_storyStripVisible && _searchQuery.isEmpty;

  bool get _isChatListAtTop =>
      !_chatScrollController.hasClients || _chatScrollController.offset <= 0;

  bool get _isSelectionMode => _selectedPubkeys.isNotEmpty;

  /// All selected chats are muted. A mixed selection still offers "Mute", so
  /// this stays true only when every selected peer is muted.
  bool get _allSelectedMuted =>
      _isSelectionMode &&
      _selectedPubkeys.every(
        (pubkey) => ChatMuteStore.isMuted(pubkey, cleanupExpired: false),
      );

  void _clearSelection() {
    if (_selectedPubkeys.isEmpty) return;
    setState(() => _selectedPubkeys.clear());
  }

  void _toggleSelection(String pubkey) {
    setState(() {
      if (!_selectedPubkeys.remove(pubkey)) {
        _selectedPubkeys.add(pubkey);
      }
    });
    _searchFocusNode.unfocus();
  }

  Future<void> _handleMuteAction() async {
    final peers = _selectedPubkeys.toList();
    if (peers.isEmpty) return;

    if (_allSelectedMuted) {
      for (final pubkey in peers) {
        await ChatMuteStore.unmute(pubkey);
      }
      if (mounted) _clearSelection();
      return;
    }

    final choice = await showMuteChatDialog(context);
    if (choice == null || !mounted) return;
    for (final pubkey in peers) {
      switch (choice) {
        case MuteDurationChoice.eightHours:
          await ChatMuteStore.muteFor(pubkey, const Duration(hours: 8));
          break;
        case MuteDurationChoice.oneWeek:
          await ChatMuteStore.muteFor(pubkey, const Duration(days: 7));
          break;
        case MuteDurationChoice.always:
          await ChatMuteStore.muteForever(pubkey);
          break;
      }
    }
    if (mounted) _clearSelection();
  }

  Future<void> _handlePinAction() async {
    if (_selectedPubkeys.length != 1) return;
    final pubkey = _selectedPubkeys.first;
    if (ChatPinStore.isPinned(pubkey)) {
      await ChatPinStore.unpin(pubkey);
      ChatmeToast.show('Chat unpinned');
    } else {
      await ChatPinStore.pruneMissing(Hive.box<Contact>('contacts').containsKey);
      final pinned = await ChatPinStore.pin(pubkey);
      ChatmeToast.show(
        pinned
            ? 'Chat pinned'
            : 'You can pin up to ${ChatPinStore.maxPins} chats',
      );
    }
    if (mounted) _clearSelection();
  }

  Future<void> _handleDeleteAction() async {
    final contactsBox = Hive.box<Contact>('contacts');
    final contacts = _selectedPubkeys
        .map((pubkey) => contactsBox.get(pubkey))
        .whereType<Contact>()
        .toList();
    if (contacts.isEmpty) return;

    final cleared = await _showDeleteDialog(contacts);
    if (cleared && mounted) _clearSelection();
  }

  void _onPullDownStart(PointerDownEvent event) {
    if (!_canRevealStoryStrip) return;
    _storyPullStartY = event.position.dy;
    _storyPullDistance = 0;
    _storyPullHapticFired = false;
  }

  void _onPullDownMove(PointerMoveEvent event) {
    final startY = _storyPullStartY;
    if (startY == null || !_canRevealStoryStrip) return;
    if (!_isChatListAtTop) {
      _resetPullDown();
      return;
    }

    final dy = event.position.dy - startY;
    if (dy <= 0) return;
    _storyPullDistance = dy;
    if (_storyPullDistance >= _storyPullThreshold && !_storyPullHapticFired) {
      HapticFeedback.mediumImpact();
      _storyPullHapticFired = true;
    }
  }

  void _onPullDownEnd(PointerUpEvent event) => _finishPullDown();

  void _onPullDownCancel(PointerCancelEvent event) => _finishPullDown();

  void _finishPullDown() {
    if (_canRevealStoryStrip && _storyPullDistance >= _storyPullThreshold) {
      setState(() => _storyStripRevealed = true);
    }
    _resetPullDown();
  }

  void _resetPullDown() {
    _storyPullStartY = null;
    _storyPullDistance = 0;
    _storyPullHapticFired = false;
  }

  Future<void> _markAllChatsAsRead() {
    if (!mounted || _isMarkingAllRead) return Future.value();
    _isMarkingAllRead = true;
    return markAllChatsAsRead(widget.relayManager).whenComplete(() {
      if (mounted) _isMarkingAllRead = false;
    });
  }

  Widget _buildHighlightedText(String text, String query) {
    if (query.isEmpty || !text.toLowerCase().contains(query.toLowerCase())) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: ChatmeColors.textSecondary, fontSize: 14),
      );
    }

    final List<TextSpan> spans = [];
    final String lowercaseText = text.toLowerCase();
    final String lowercaseQuery = query.toLowerCase();

    int start = 0;
    int indexOfHighlight;

    while ((indexOfHighlight = lowercaseText.indexOf(lowercaseQuery, start)) !=
        -1) {
      // Text before highlighted segment
      if (indexOfHighlight > start) {
        spans.add(TextSpan(text: text.substring(start, indexOfHighlight)));
      }

      // Highlighted segment (bold)
      spans.add(TextSpan(
        text: text.substring(indexOfHighlight, indexOfHighlight + query.length),
        style: const TextStyle(
          color: ChatmeColors.textPrimary,
          fontWeight: FontWeight.bold,
        ),
      ));

      start = indexOfHighlight + query.length;
    }

    // Remaining text after last highlight
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
    }

    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: const TextStyle(color: ChatmeColors.textSecondary, fontSize: 14),
        children: spans,
      ),
    );
  }

  Widget _buildStatusIcon(String status, Color color) {
    switch (status) {
      case 'pending':
      case 'sending':
        return Icon(Icons.access_time_rounded,
            size: 13, color: color.withAlpha(120));
      case 'sent':
        return Icon(Icons.done, size: 13, color: color.withAlpha(153));
      case 'read':
        return ValueListenableBuilder(
          valueListenable:
              Hive.box('settings').listenable(keys: ['read_receipts_enabled']),
          builder: (context, _, __) {
            if (!AppSettings.instance.readReceiptsEnabled) {
              return Icon(Icons.done, size: 13, color: color.withAlpha(153));
            }
            return const Icon(Icons.done_all,
                size: 13, color: ChatmeColors.accentPrimary);
          },
        );
      case 'error':
        return const Icon(Icons.error_outline,
            size: 13, color: ChatmeColors.statusDanger);
      default:
        return Icon(Icons.done, size: 13, color: color.withAlpha(153));
    }
  }

  PreferredSizeWidget _buildSelectionAppBar() {
    final bool unmute = _allSelectedMuted;
    return AppBar(
      centerTitle: false,
      titleSpacing: 8,
      leading: IconButton(
        key: const Key('chat-selection-back'),
        icon: const Icon(Icons.arrow_back_ios_rounded),
        onPressed: _clearSelection,
      ),
      title: Text(
        '${_selectedPubkeys.length} selected',
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 18,
          color: ChatmeColors.textPrimary,
        ),
      ),
      actions: [
        if (_selectedPubkeys.length == 1)
          IconButton(
            key: const Key('chat-pin-action'),
            tooltip: ChatPinStore.isPinned(_selectedPubkeys.first)
                ? 'Unpin'
                : 'Pin',
            icon: Icon(
              ChatPinStore.isPinned(_selectedPubkeys.first)
                  ? Icons.push_pin
                  : Icons.push_pin_outlined,
              color: ChatmeColors.textPrimary,
            ),
            onPressed: _handlePinAction,
          ),
        IconButton(
          key: const Key('chat-mute-action'),
          tooltip: unmute ? 'Unmute' : 'Mute',
          icon: Icon(
            unmute ? Icons.notifications_active : Icons.notifications_off,
            color: ChatmeColors.textPrimary,
          ),
          onPressed: _handleMuteAction,
        ),
        IconButton(
          key: const Key('chat-delete-action'),
          tooltip: 'Delete',
          icon: const Icon(
            Icons.delete_outline,
            color: ChatmeColors.textPrimary,
          ),
          onPressed: _handleDeleteAction,
        ),
      ],
      elevation: 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSelection();
      },
      child: GestureDetector(
      onTap: () => _searchFocusNode.unfocus(),
      child: Scaffold(
        appBar: _isSelectionMode ? _buildSelectionAppBar() : AppBar(
          centerTitle: false,
          titleSpacing: 16,
          title: const Text(
            'Chatme',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              color: ChatmeColors.accentPrimary,
            ),
          ),
          actions: [
            if (_isPostingStory)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    color: ChatmeColors.accentPrimary,
                    strokeWidth: 2,
                  ),
                ),
              ),
            ChatmeMenuButton<String>(
              icon: Icon(Icons.more_vert,
                  color: Theme.of(context).iconTheme.color),
              entries: const [
                ChatmeMenuEntry(
                  value: 'mark_all_read',
                  label: 'Mark all as read',
                ),
                ChatmeMenuEntry(
                  value: 'add_story',
                  label: 'Add story',
                ),
              ],
              onSelected: (value) {
                if (value == 'mark_all_read') _markAllChatsAsRead();
                if (value == 'add_story') _addStory();
              },
            ),
          ],
          elevation: 0,
        ),
        body: Column(
          children: [
            if (_searchQuery.isEmpty && _storyStripVisible)
              StoryStrip(
                relayManager: widget.relayManager,
                onAddStory: _addStory,
                onOpenAuthor: _openStoryAuthor,
              ),
            ChatmeSearchBar(
              controller: _searchController,
              focusNode: _searchFocusNode,
              hintText: 'Search',
              onChanged: (val) {
                _clearSelection();
                setState(() {
                  _searchQuery = val.toLowerCase();
                  _showAllGlobalPeople = false;
                });
                _globalPeopleSearch.schedule(_searchQuery);
              },
              onClear: () {
                _clearSelection();
                setState(() {
                  _searchQuery = "";
                  _showAllGlobalPeople = false;
                });
                _globalPeopleSearch.schedule('');
              },
            ),
            ValueListenableBuilder<CallState>(
              valueListenable: CallManager.instance.callStateNotifier,
              builder: (context, callState, _) {
                if (callState == CallState.idle ||
                    callState == CallState.ending ||
                    callState == CallState.error) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: CallFloatingBar(relay: widget.relayManager),
                );
              },
            ),
            Expanded(
              child: Listener(
                onPointerDown: _onPullDownStart,
                onPointerMove: _onPullDownMove,
                onPointerUp: _onPullDownEnd,
                onPointerCancel: _onPullDownCancel,
                child: ValueListenableBuilder<Box<Contact>>(
                valueListenable: Hive.box<Contact>('contacts').listenable(),
                builder: (context, contactBox, _) {
                  // One rebuild per flushed chat batch or draft change; drafts
                  // are read straight from the box below.
                  return AnimatedBuilder(
                    animation: Listenable.merge([
                      Hive.box('chats').listenable(),
                      ChatDrafts.revision,
                    ]),
                    builder: (context, _) {
                      final myPubkey = AppSettings.instance.myPubkey;
                      final contactList = contactBox.values.toList();

                      // 1. Filter saved contacts by name (only during search)
                      List<Contact> filteredSavedContacts = [];
                      if (_searchQuery.isNotEmpty) {
                        filteredSavedContacts = contactList.where((c) {
                          return c.isSaved &&
                              c.name.toLowerCase().contains(_searchQuery);
                        }).toList();
                      }

                      // 2. Chat previews (name or pubkey match)
                      List<Map<String, dynamic>> chatPreviews = [];

                      // 3. Message body matches
                      List<Map<String, dynamic>> messageResults = [];

                      for (var contact in contactList) {
                        final String displayName =
                            AppSettings.getContactDisplayName(contact);

                        bool nameMatches = _searchQuery.isNotEmpty &&
                              (displayName
                                      .toLowerCase()
                                      .contains(_searchQuery) ||
                                contact.pubkey
                                    .toLowerCase()
                                    .contains(_searchQuery));

                        // Only inspect messages when searching message bodies
                        if (_searchQuery.length >= 2) {
                          final chatKey = ChatManager.instance
                              .getChatKey(myPubkey, contact.pubkey);
                          for (var m in ChatManager.instance
                              .messagesForChatSync(chatKey)) {
                            if (m.plaintext
                                .toLowerCase()
                                .contains(_searchQuery)) {
                              messageResults.add({
                                'contact': contact,
                                'message': m,
                              });
                            }
                          }
                        }

                        final String? draft = ChatDrafts.read(contact.pubkey);

                        if ((contact.lastChatTime > 0 ||
                                contact.lastMessage.isNotEmpty ||
                                draft != null) &&
                            (_searchQuery.isEmpty || nameMatches)) {
                          chatPreviews.add({
                            'contact': contact,
                            'lastMsg': null,
                            'time': contact.lastChatTime,
                          });
                        }
                      }

                      // Pinned chats first, the rest by most recent. Pins are
                      // ignored while searching.
                      ChatPinStore.sortChats<Map<String, dynamic>>(
                        chatPreviews,
                        pubkeyOf: (e) => (e['contact'] as Contact).pubkey,
                        timeOf: (e) => e['time'] as int,
                        pinsFirst: _searchQuery.isEmpty,
                      );

                      final globalResults = _globalPeopleSearch.results;
                      final showGlobalSection = _searchQuery.trim().length >= 2 &&
                          (_globalPeopleSearch.isSearching ||
                              globalResults.isNotEmpty);

                      if (chatPreviews.isEmpty &&
                          filteredSavedContacts.isEmpty &&
                          messageResults.isEmpty &&
                          !showGlobalSection) {
                        return _searchQuery.isEmpty
                            ? _buildEmptyState()
                            : _buildNoResultState();
                      }

                      return ListView(
                          controller: _chatScrollController,
                        padding: EdgeInsets.only(
                          bottom: ChatmeNavInset.of(context),
                        ),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        children: [
                          if (showGlobalSection)
                            ..._buildGlobalPeopleSection(globalResults),
                          // Contacts section (search only)
                          if (_searchQuery.isNotEmpty &&
                              filteredSavedContacts.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                              child: Text("CONTACTS",
                                  style: TextStyle(
                                      color: ChatmeColors.textMuted,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11,
                                      letterSpacing: 1.2)),
                            ),
                              ...filteredSavedContacts.map((contact) =>
                                  _buildContactItem(contact, null)),
                            const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: Divider(height: 1, thickness: 0.1)),
                          ],

                          // Chats section
                          if (chatPreviews.isNotEmpty) ...[
                            if (_searchQuery.isNotEmpty)
                              const Padding(
                                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                                child: Text("CHATS",
                                    style: TextStyle(
                                        color: ChatmeColors.textMuted,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 11,
                                        letterSpacing: 1.2)),
                              ),
                            ...chatPreviews.map((item) => _buildContactItem(
                                item['contact'] as Contact,
                                item['lastMsg'] as ChatMessage?)),
                            if (_searchQuery.isNotEmpty &&
                                messageResults.isNotEmpty)
                              const Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 16),
                                  child: Divider(height: 1, thickness: 0.1)),
                          ],

                          // Messages section (search only)
                          if (_searchQuery.isNotEmpty &&
                              messageResults.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                              child: Text("MESSAGES",
                                  style: TextStyle(
                                      color: ChatmeColors.textMuted,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11,
                                      letterSpacing: 1.2)),
                            ),
                            ...messageResults.map((res) {
                              final contact = res['contact'] as Contact;
                              final msg = res['message'] as ChatMessage;
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 4),
                                title: Text(
                                  AppSettings.getContactDisplayName(contact),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: ChatmeColors.textMuted),
                                ),
                                subtitle: Row(
                                  children: [
                                    if (msg.senderPubkey == myPubkey)
                                      const Text("You: ",
                                          style: TextStyle(
                                                color:
                                                    ChatmeColors.accentPrimary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14)),
                                    Expanded(
                                      child: _buildHighlightedText(
                                          msg.plaintext, _searchQuery),
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                          builder: (context) =>
                                              ChatDetailScreen(
                                                contact: contact,
                                                relayManager:
                                                    widget.relayManager,
                                                initialMessageId: msg.id,
                                              )));
                                  _resetSearchAfterOpeningChat();
                                },
                              );
                            }),
                          ],
                        ],
                      );
                    },
                  );
                },
              ),
            ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  /// Shared typography with the CONTACTS rows shown while searching Chats.
  static TextStyle _contactTitleStyle(BuildContext context) => TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: 16,
        color: Theme.of(context).iconTheme.color,
      );

  static const TextStyle _contactTimeStyle = TextStyle(
    fontSize: 11,
    color: ChatmeColors.textMuted,
  );

  List<Widget> _buildGlobalPeopleSection(
    List<Map<String, String>> results,
  ) {
    final visible = _showAllGlobalPeople ? results : results.take(3).toList();
    final canToggle = results.length > 3;
    const headerStyle = TextStyle(
      color: ChatmeColors.textMuted,
      fontWeight: FontWeight.bold,
      fontSize: 11,
      letterSpacing: 1.2,
    );

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text("GLOBAL SEARCH", style: headerStyle),
            if (canToggle)
              GestureDetector(
                onTap: () => setState(
                    () => _showAllGlobalPeople = !_showAllGlobalPeople),
                behavior: HitTestBehavior.opaque,
                child: Text(
                  _showAllGlobalPeople ? 'Show less' : 'Show more',
                  style: _contactTimeStyle,
                ),
              ),
          ],
        ),
      ),
      if (_globalPeopleSearch.isSearching && results.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              ),
              SizedBox(width: 10),
              Text('Searching...',
                  style:
                      TextStyle(color: ChatmeColors.textMuted, fontSize: 12)),
            ],
          ),
        )
      else ...[
        ...visible.map((res) => ListTile(
              leading: UserAvatar(
                pubkey: res['pubkey'] ?? '',
                name: res['username'],
                radius: 26,
                relayManager: widget.relayManager,
              ),
              title: Text(
                res['username'] ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _contactTitleStyle(context),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildPreviewText(
                        draft: null,
                        text: AppSettings.formatDisplayName(
                            res['pubkey'] ?? ''),
                        isMissedCall: false,
                      ),
                    ),
                  ],
                ),
              ),
              onTap: () => _openGlobalPerson(res),
            )),
        if (_globalPeopleSearch.isSearching)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
                SizedBox(width: 10),
                Text('Searching more...',
                    style: TextStyle(
                        color: ChatmeColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
      ],
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Divider(height: 1, thickness: 0.1),
      ),
    ];
  }

  void _resetSearchAfterOpeningChat() {
    _searchFocusNode.unfocus();
    if (_searchController.text.isEmpty && _searchQuery.isEmpty) return;
    _searchController.clear();
    setState(() {
      _searchQuery = "";
      _showAllGlobalPeople = false;
    });
    _globalPeopleSearch.schedule('');
  }

  void _openGlobalPerson(Map<String, String> res) {
    _searchFocusNode.unfocus();
    final normalizedPubkey = KeyUtils.normalizeToHex(res['pubkey']!);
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
    _resetSearchAfterOpeningChat();
  }

  Widget _buildNoResultState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.search_off_rounded,
              size: 70, color: ChatmeColors.textSubtle),
          const SizedBox(height: 16),
          Text(
            'No results for "$_searchQuery"',
            style: const TextStyle(color: ChatmeColors.textMuted, fontSize: 15),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewText({
    required String? draft,
    required String text,
    required bool isMissedCall,
  }) {
    final TextStyle baseStyle = TextStyle(
      fontSize: 14,
      color: isMissedCall
          ? ChatmeColors.statusDanger
          : ChatmeColors.textSecondary,
    );

    if (draft == null) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    // Only the label is accented; the draft itself reads like a normal preview.
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(
            text: 'Draft:',
            style: TextStyle(color: ChatmeColors.accentPrimary),
          ),
          TextSpan(text: ' $draft'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: baseStyle,
    );
  }

  Widget _buildContactItem(Contact contact, ChatMessage? lastMsg) {
    final myPubkey = AppSettings.instance.myPubkey;
    final String displayName = AppSettings.getContactDisplayName(contact);
    final bool isSelected = _selectedPubkeys.contains(contact.pubkey);
    // No cleanup here: a build must not bump the revision it is listening to.
    final bool isMuted =
        ChatMuteStore.isMuted(contact.pubkey, cleanupExpired: false);
    final bool isPinned = ChatPinStore.isPinned(contact.pubkey);

    final isMe = lastMsg?.senderPubkey == myPubkey;
    final String? draft = ChatDrafts.read(contact.pubkey);

    final String rawMessageText = draft != null
        ? 'Draft: $draft'
        : (lastMsg != null
            ? lastMsg.plaintext
            : (contact.lastMessage.isNotEmpty
                ? contact.lastMessage
                : 'Tap to start chatting'));

    final bool isCall = CallBubblePayload.looksLikeCall(rawMessageText);
    IconData? callIcon;
    Color? callIconColor;
    String callLabel = '';

    if (isCall) {
      final call = CallBubblePayload.tryParse(rawMessageText)!;
      callIcon = callIconFor(
        direction: call.direction,
        mediaType: call.mediaType,
      );
      callIconColor = call.isMissed
          ? ChatmeColors.statusDanger
          : ChatmeColors.textSecondary;
      callLabel = call.isMissed
          ? 'Missed Call'
          : (call.isIncoming ? 'Incoming Call' : 'Outgoing Call');

      if (call.durationSeconds > 0) {
        callLabel =
            '$callLabel (${DurationUtils.formatCallDuration(call.durationSeconds)})';
      }
    }

    return ListTile(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            onTap: () {
              if (_isSelectionMode) {
                _toggleSelection(contact.pubkey);
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => ContactProfilePage(
                    contact: contact,
                    relayManager: widget.relayManager,
                  ),
                ),
              );
            },
            child: UserAvatar(
              pubkey: contact.pubkey,
              name: displayName,
              radius: 26,
              relayManager: widget.relayManager,
            ),
          ),
          if (isSelected)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 18,
                height: 18,
                decoration: const BoxDecoration(
                  color: ChatmeColors.accentPrimary,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 13,
                  color: ChatmeColors.onAccent,
                ),
              ),
            ),
        ],
      ),
      selected: isSelected,
      selectedTileColor: ChatmeColors.surfaceAction,
      title: Text(
        displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _contactTitleStyle(context),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            if (lastMsg != null && isMe && !isCall) ...[
              _buildStatusIcon(lastMsg.status, ChatmeColors.textSecondary),
              const SizedBox(width: 4),
            ],
            if (isCall && callIcon != null) ...[
              Icon(callIcon, size: 16, color: callIconColor),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: _buildPreviewText(
                draft: draft,
                text: isCall ? callLabel : rawMessageText,
                isMissedCall:
                    isCall && rawMessageText.contains(':missed:'),
              ),
            ),
          ],
        ),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            TimeUtils.formatTimeHumanized(
                lastMsg?.timestamp ?? contact.lastChatTime),
            style: _contactTimeStyle,
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isMuted)
                const Icon(
                  Icons.notifications_off,
                  size: 18,
                  color: ChatmeColors.textMuted,
                ),
              if (isMuted && isPinned) const SizedBox(width: 6),
              if (isPinned)
                const Icon(
                  Icons.push_pin,
                  size: 18,
                  color: ChatmeColors.textMuted,
                ),
              if ((isMuted || isPinned) && contact.unreadCount > 0)
                const SizedBox(width: 6),
              if (contact.unreadCount > 0)
                Badge.count(
                  count: contact.unreadCount,
                  backgroundColor: ChatmeColors.statusDanger,
                  textColor: ChatmeColors.textPrimary,
                )
              else if (!isMuted && !isPinned)
                const SizedBox(width: 18, height: 18),
            ],
          ),
        ],
      ),
      onLongPress: () => _toggleSelection(contact.pubkey),
      onTap: () {
        if (_isSelectionMode) {
          _toggleSelection(contact.pubkey);
          return;
        }
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ChatDetailScreen(
              contact: contact,
              relayManager: widget.relayManager,
            ),
          ),
        );
        _resetSearchAfterOpeningChat();
      },
    );
  }

  Future<void> _addStory() async {
    if (_isPreparingStory || _isPostingStory) return;
    _isPreparingStory = true;

    StoryPrepareResult? prepared;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickMedia();
      if (picked == null || !mounted) return;

      prepared = await Navigator.of(context).push<StoryPrepareResult>(
        MaterialPageRoute(
          builder: (_) => StoryPreparePage(
            mediaPath: picked.path,
            isVideo:
                StoryPreparePage.isVideoMedia(picked.path, picked.mimeType),
          ),
        ),
      );
    } finally {
      if (mounted) _isPreparingStory = false;
    }
    if (prepared == null || !mounted || _isPostingStory) return;

    setState(() => _isPostingStory = true);
    try {
      await StoryManager.instance.createStory(
        relay: widget.relayManager,
        file: prepared.file,
        mimeType: prepared.mimeType,
        width: prepared.width,
        height: prepared.height,
        durationSeconds: prepared.durationSeconds,
        caption: prepared.caption,
      );
      if (!mounted) return;
      ChatmeToast.show('Story posted');
    } catch (e) {
      if (!mounted) return;
      ChatmeToast.show('Story failed: $e');
    } finally {
      if (mounted) {
        setState(() => _isPostingStory = false);
      }
    }
  }

  void _openStoryAuthor(String authorPubkey) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryViewerPage(
          relayManager: widget.relayManager,
          initialAuthorPubkey: authorPubkey,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Remix.chat_3_line, size: 80, color: ChatmeColors.textSubtle),
          SizedBox(height: 20),
          Text('No conversations yet',
              style: TextStyle(color: ChatmeColors.textMuted)),
        ],
      ),
    );
  }

  Future<void> _clearChatFor(Contact contact) async {
    final myPubkey = AppSettings.instance.myPubkey;
    final chatKey = ChatManager.instance.getChatKey(myPubkey, contact.pubkey);
    await ChatManager.instance.deleteChatHistory(chatKey);
    ChatDrafts.clear(contact.pubkey);
    await ChatPinStore.unpin(contact.pubkey);
    if (!contact.isSaved) {
      await Hive.box<Contact>('contacts').delete(contact.pubkey);
    }
  }

  Future<bool> _showDeleteDialog(List<Contact> contacts) async {
    if (contacts.isEmpty) return false;
    final names =
        contacts.map(AppSettings.getContactDisplayName).join(', ');
    final confirmed = await showConfirmDialog(
      context,
      title: 'Clear chat history?',
      message:
          'All messages with $names will be permanently deleted. This action cannot be undone.',
      confirmLabel: 'Delete all',
    );

    if (confirmed) {
      for (final contact in contacts) {
        await _clearChatFor(contact);
      }
      HapticFeedback.vibrate();
    }

    _searchFocusNode.unfocus();
    return confirmed;
  }
}
