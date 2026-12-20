// room_chat.dart

import 'core/theme/chatme_colors.dart';
import 'core/utils/unseen_message.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';
import 'package:anchored_list/anchored_list.dart';
import 'call_manager.dart';
import 'call_overlay.dart';
import 'calls/call_bubble_payload.dart';
import 'calls/call_call_icon.dart';
import 'calls/call_media_type.dart';
import 'relay_manager.dart';
import 'chat_manager.dart';
import 'services/app_settings.dart';
import 'services/chat_reply.dart';
import 'services/chat_drafts.dart';
import 'services/chatme_toast.dart';
import 'models/contact.dart';
import 'models/chat_message.dart';
import 'notification_handler.dart';
import 'package:remixicon/remixicon.dart';
import 'core/utils/debug_logger.dart';
import 'core/utils/duration_utils.dart';
import 'ui/chat_image_crop_page.dart';
import 'ui/chat_video_trim_page.dart';
import 'widgets/user_avatar.dart';
import 'ui/contacts/contact_profile.dart';
import 'core/utils/temp_id.dart';
import 'services/link_preview_service.dart';
import 'services/recent_media.dart';
import 'widgets/message_bubble.dart';
import 'widgets/message_highlight.dart';
import 'widgets/voice_waveform.dart';
import 'widgets/chat_media_attachment_panel.dart';
import 'widgets/chat_composer_layout.dart';
import 'widgets/chatme_glass_edge.dart';
import 'widgets/confirm_dialog.dart';
import 'widgets/chat_reaction_popup.dart';
import 'widgets/chat_reaction_picker_sheet.dart';
import 'services/image_prepare.dart';
import 'services/video_metadata.dart';
import 'package:image_picker/image_picker.dart';
import 'services/just_audio_backend.dart';
import 'services/record_backend.dart';
import 'services/voice_recorder.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'services/keyboard_height.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart' as emoji;

const double _composerBarHeight = 52.0;
const double _composerBarRadius = 26.0;
const double _composerBarInset = 6.0;
const double _composerInnerRadius = _composerBarRadius - _composerBarInset;
const double _composerSendSize = 42.0;
const double _listSidePadding = 8.0;
const double _listEdgeGap = 8.0;
const double _floatingHeaderHeight = 54.0;
const double _floatingHeaderTopGap = 2.0;
const double _floatingHeaderBottomGap = 8.0;
const double _floatingHeaderHorizontal = 6.0;
const double _floatingHeaderItemGap = 6.0;
const int _chatScrimAlpha = 180;
const double _composerScrimFade = 24.0;

class ChatDetailScreen extends StatefulWidget {
  final Contact contact;
  final RelayManager relayManager;

  /// A picture from the viewer that should become the reply target.
  final ChatMessage? initialReply;

  /// A message to scroll to and highlight once the chat has opened.
  final String? initialMessageId;

  const ChatDetailScreen({
    super.key,
    required this.contact,
    required this.relayManager,
    this.initialReply,
    this.initialMessageId,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

// Flutter opens the IME when a focused node consumes its keyboard token.
// Swallowing that token keeps the caret without raising the keyboard; an
// explicit user action opts in before the focus change is applied.
class _ComposerFocusNode extends FocusNode {
  bool _allowKeyboardOnNextFocus = false;

  void allowKeyboardOnNextFocus() {
    _allowKeyboardOnNextFocus = true;
  }

  @override
  bool consumeKeyboardToken() {
    final bool consumed = super.consumeKeyboardToken();
    final bool allowed = _allowKeyboardOnNextFocus;
    _allowKeyboardOnNextFocus = false;
    return consumed && allowed;
  }
}

class _ChatDetailScreenState extends State<ChatDetailScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final TextEditingController _messageController = TextEditingController();
  final _ComposerFocusNode _focusNode = _ComposerFocusNode();

  final AnchoredListController _anchoredController = AnchoredListController();
  final ScrollController _scrollController = ScrollController();

  List<ChatMessage> _cachedMessages = [];
  int _previousMessageCount = -1;
  // True when the chat box has new content since the last read. The list only
  // re-scans the box while this is set, so a composer inset change (for
  // example every frame of the keyboard animation) reuses the cached list.
  bool _messagesDirty = true;
  ValueListenable<Box<ChatMessage>>? _chatMessagesListenable;
  String? _chatMessagesListenableKey;

  bool _isSending = false;
  bool _hasText = false;
  bool _isRecording = false;
  Timer? _recordTicker;
  bool _showScrollButton = false;
  bool _userIsNearBottom = true;
  bool _isUserScrolling = false;
  bool _isCompensatingScroll = false;

  ChatMessage? _replyingTo;
  final Set<String> _highlightedIds = {};
  ChatScreenHandle? _chatHandle;

  Timer? _previewDebounce;
  Timer? _draftSaveTimer;
  String? _composerUrl;
  String? _dismissedUrl;
  LinkPreviewData? _composerPreview;
  final RecentMediaRepository _recentMediaRepository = RecentMediaRepository();

  // Attachment panel <-> keyboard dock. Items are published before their
  // thumbnails resolve so tapping the clip never waits on the gallery.
  bool _isAttachmentPanelOpen = false;
  // While the keyboard takes the dock back, the panel stays mounted behind it
  // so the composer never steps down through an empty frame.
  bool _isAttachmentPanelClosing = false;
  // The dock keeps this compact height in both states. Expanding only grows a
  // sheet above the composer, so the input bar never moves.
  double _attachmentPanelHeight = 0.0;
  double _attachmentPanelExpandedHeight = 0.0;
  bool _attachmentPanelExpanded = false;
  late final AnimationController _attachmentSheetController;
  final ValueNotifier<bool> _attachmentPanelMounted = ValueNotifier<bool>(false);
  int _attachmentPanelCloseToken = 0;
  Timer? _attachmentPanelCloseTimer;
  final ScrollController _recentMediaScrollController = ScrollController();
  final ValueNotifier<List<RecentMediaItem>> _recentMediaItems =
      ValueNotifier<List<RecentMediaItem>>(const <RecentMediaItem>[]);
  final ValueNotifier<int> _recentMediaExpectedCount = ValueNotifier<int>(0);
  bool _recentMediaLoadStarted = false;
  bool _recentMediaLoading = false;
  bool _recentMediaReachedEnd = false;
  int _recentMediaPage = 0;

  // Emoji panel <-> keyboard dock.
  bool _isEmojiPanelOpen = false;
  bool _isEmojiPanelClosing = false;
  double _emojiPanelHeight = 0.0;

  // Our own keyboard intent. viewInsets changes frame by frame while the IME
  // slides, so it must never decide whether a focus change is needed.
  bool _wantsKeyboard = false;
  // Guards the silent caret refocus: it must not be read as a keyboard request.
  bool _isRestoringComposerCaret = false;

  // Whether the panel is mounted. Changing it rebuilds only the dock, so the
  // panel can leave at the end of the keyboard animation without rebuilding
  // the whole chat screen in the middle of a frame.
  final ValueNotifier<bool> _emojiPanelMounted = ValueNotifier<bool>(false);
  Widget? _cachedEmojiPanel;
  bool? _cachedEmojiPanelDark;
  double? _cachedEmojiPanelSafeBottom;
  double _keyboardInsetBottom = 0.0;
  bool _wasLandscape = false;
  int _emojiPanelCloseToken = 0;
  Timer? _emojiPanelCloseTimer;
  Timer? _keyboardSettleTimer;
  late final AnimationController _emojiRevealController;

  final ValueNotifier<double> _dragOffsetNotifier = ValueNotifier<double>(0.0);
  String? _draggingId;

  int _newMessagesCount = 0;

  bool _isMarkingRead = false;
  bool _markReadAgain = false;
  bool _suppressChatRebuild = false;
  Widget? _lastChatListWidget;
  double _lastChatListBottomInset = -1;

  String _floatingDate = "";
  bool _showFloatingDate = false;

  Timer? _floatingDateTimer;
  Timer? _scrollIdleTimer;

  OverlayEntry? _reactionOverlayEntry;

  @override
  void initState() {
    super.initState();
    // A valid selection keeps EditableText from calling requestKeyboard() while
    // repairing an invalid one on the first quiet focus.
    _messageController.selection = const TextSelection.collapsed(offset: 0);
    _restoreDraft();
    _emojiRevealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _attachmentSheetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    WidgetsBinding.instance.addObserver(this);
    NotificationHandler.clearNotification(
      widget.contact.pubkey,
      publishSummary: false,
    );
    widget.relayManager.currentlyChattingWith = widget.contact.pubkey;
    NotificationHandler.activeChatPubkey = widget.contact.pubkey;
    widget.relayManager.onMessageReceived = () async {
      if (!mounted) return;

      if (_userIsNearBottom) {
        _markAllAsRead();
      }

      setState(() {});
    };
    widget.relayManager.onIncomingMessageSaved = (peerPubkey) {
      if (!mounted) return;
      if (!shouldCountUnseen(
        peerPubkey: peerPubkey,
        openPubkey: widget.contact.pubkey,
        nearBottom: _userIsNearBottom,
      )) {
        return;
      }
      setState(() => _newMessagesCount++);
    };

    _anchoredController.itemPositions.addListener(_handlePositionsChanged);
    _scrollController.addListener(_handleScrollChanged);
    _messageController.addListener(_onComposerChanged);
    _messageController.addListener(_onTextPresenceChanged);
    _focusNode.addListener(_handleComposerFocusChanged);
    if (widget.initialReply != null) {
      _replyingTo = widget.initialReply;
    }
    // Keep the caret ready on every room entry. Only an explicit reply opts in
    // to the keyboard; opening the room itself stays silent.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialReply != null) {
        _focusComposer();
      } else {
        _focusNode.requestFocus();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markAllAsRead();
    });
    if (widget.initialMessageId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpAfterRouteOpens());
    }
  }

  Animation<double>? _openAnimation;

  void _jumpAfterRouteOpens() {
    if (!mounted) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) {
      _scrollToMessage(widget.initialMessageId);
      return;
    }
    _openAnimation = animation;
    animation.addStatusListener(_onOpenAnimationStatus);
  }

  void _onOpenAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _openAnimation?.removeStatusListener(_onOpenAnimationStatus);
    _openAnimation = null;
    if (mounted) _scrollToMessage(widget.initialMessageId);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _chatHandle?.route)) return;
    if (_chatHandle != null) ChatScreenRegistry.unregister(_chatHandle!);
    _chatHandle = ChatScreenHandle(
      pubkey: widget.contact.pubkey,
      route: route,
      onReply: _startReply,
    );
    ChatScreenRegistry.register(_chatHandle!);
  }

  void _startReply(ChatMessage message) {
    if (!canReplyTo(message)) return;
    setState(() => _replyingTo = message);
    _focusComposer();
  }

  void _focusComposer() {
    if (!mounted) return;
    // Re-enter focus even when the caret is already there, so the keyboard is
    // opened through a fresh, explicitly allowed focus change. FocusManager
    // applies the unfocus first, hence the next frame before asking again.
    if (_focusNode.hasFocus && _wantsKeyboard) return;
    _wantsKeyboard = true;
    if (_focusNode.hasFocus) {
      _focusNode.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_wantsKeyboard) _focusNode.allowKeyboardOnNextFocus();
        _focusNode.requestFocus();
      });
      return;
    }
    if (_wantsKeyboard) _focusNode.allowKeyboardOnNextFocus();
    _focusNode.requestFocus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NotificationHandler.clearNotification(
        widget.contact.pubkey,
        publishSummary: false,
      );
    }
    if (_isRecording &&
        (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)) {
      _cancelRecording();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Flush a pending debounce before the OS can stop the process.
      _saveDraft(notifyList: true);
    }
  }

  double _readKeyboardInset() {
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    return ratio <= 0 ? 0.0 : view.viewInsets.bottom / ratio;
  }

  Size _readScreenSize() {
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    return ratio <= 0 ? Size.zero : view.physicalSize / ratio;
  }

  double _emojiHeightForOpening() {
    final size = _readScreenSize();
    final landscape = size.width > size.height;
    Object? stored;
    try {
      stored = Hive.box('settings').get(KeyboardHeight.key(landscape: landscape));
    } catch (_) {}
    return KeyboardHeight.forOpening(
      keyboardNow: _readKeyboardInset(),
      stored: stored,
      screenHeight: size.height,
    );
  }

  void _rememberKeyboardHeight(double height) {
    final size = _readScreenSize();
    final key = KeyboardHeight.key(landscape: size.width > size.height);
    try {
      final box = Hive.box('settings');
      if (KeyboardHeight.shouldSave(box.get(key), height)) box.put(key, height);
    } catch (_) {}
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final size = _readScreenSize();
    final bottom = _readKeyboardInset();
    _keyboardInsetBottom = bottom;

    final landscape = size.width > size.height;
    if (landscape != _wasLandscape) {
      _wasLandscape = landscape;
      if (_isEmojiPanelOpen && !_isEmojiPanelClosing && bottom == 0) {
        setState(() => _emojiPanelHeight = _emojiHeightForOpening());
      }
      if (_isAttachmentPanelOpen && bottom == 0) {
        final height = _emojiHeightForOpening();
        setState(() {
          _emojiPanelHeight = height;
          _attachmentPanelHeight = height;
        });
      }
    }

    // A keyboard height only counts once it stopped moving, so the middle of
    // an animation is never taken for the real height.
    _keyboardSettleTimer?.cancel();
    if (KeyboardHeight.valid(bottom) != null) {
      _keyboardSettleTimer = Timer(const Duration(milliseconds: 120), _onKeyboardSettled);
    }

  }

  void _onKeyboardSettled() {
    if (!mounted) return;
    final height = _keyboardInsetBottom;
    if (KeyboardHeight.valid(height) == null) return;
    _rememberKeyboardHeight(height);
    if (_isEmojiPanelOpen && _isEmojiPanelClosing) _finishEmojiPanelDismiss();
    if (_isAttachmentPanelOpen && _isAttachmentPanelClosing) {
      _finishAttachmentPanelDismiss();
    }
  }

  void _handleComposerFocusChanged() {
    if (!mounted || _isRestoringComposerCaret) return;
    if (_focusNode.hasFocus && _isAttachmentPanelOpen) {
      // The user tapped the field: give the keyboard its place back without
      // dropping the panel first. Already-closing is fine, the request is the
      // same and must not restart the cycle.
      if (!_isAttachmentPanelClosing) _openKeyboardFromAttachmentPanel();
      return;
    }
    if (_focusNode.hasFocus && _isEmojiPanelOpen && !_isEmojiPanelClosing) {
      _restoreKeyboardFromEmojiPanel();
    }
  }

  void _toggleEmojiPanel() {
    if (_isAttachmentPanelOpen) _closeAttachmentPanel();
    if (_isEmojiPanelOpen && _isEmojiPanelClosing) {
      // The icon has already flipped back to emoji. A fast tap must honor what
      // is on screen instead of starting another keyboard restore.
      _emojiPanelCloseToken++;
      _emojiPanelCloseTimer?.cancel();
      _wantsKeyboard = false;
      setState(() => _isEmojiPanelClosing = false);
      _emojiRevealController.value = 1.0;
      _restoreComposerCaretSilently();
      return;
    }
    if (_isEmojiPanelOpen) {
      _restoreKeyboardFromEmojiPanel();
    } else {
      _openEmojiPanel();
    }
  }

  void _openEmojiPanel() {
    final hasKeyboard = _readKeyboardInset() > 0;

    _wantsKeyboard = false;
    _emojiPanelCloseToken++;
    _emojiPanelCloseTimer?.cancel();

    _emojiPanelMounted.value = true;
    setState(() {
      _isEmojiPanelOpen = true;
      _isEmojiPanelClosing = false;
      final height = _emojiHeightForOpening();
      _emojiPanelHeight = height;
      _attachmentPanelHeight = height;
    });

    if (hasKeyboard) {
      // The keyboard already fills the dock, so the panel is laid out under it
      // at full height and nothing moves when the keyboard goes away.
      _emojiRevealController.value = 1.0;
    } else {
      _emojiRevealController.value = 0.0;
      _emojiRevealController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }

    _restoreComposerCaretSilently();
  }

  // Bring the caret back without a keyboard token: the field stays focused so
  // it looks alive, while the custom node keeps the IME connection shut. The
  // refocus frame has no panel-state guard, because a fast tap may change that
  // state in between and dropping the refocus would lose the caret.
  //
  // [allowWithoutPanel] lets a caller ask for the caret right after closing
  // the last panel: the field should stay alive even though no panel is open.
  void _restoreComposerCaretSilently({bool allowWithoutPanel = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!allowWithoutPanel && !_isEmojiPanelOpen && !_isAttachmentPanelOpen) {
        return;
      }
      _focusNode.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _isRestoringComposerCaret = true;
        // A tap may have asked for the keyboard between the two frames.
        if (_wantsKeyboard) _focusNode.allowKeyboardOnNextFocus();
        _focusNode.requestFocus();
        scheduleMicrotask(() {
          _isRestoringComposerCaret = false;
        });
      });
    });
  }

  void _restoreKeyboardFromEmojiPanel() {
    if (!mounted) return;
    if (!_isEmojiPanelOpen) {
      _focusComposer();
      return;
    }

    final token = ++_emojiPanelCloseToken;
    if (!_isEmojiPanelClosing) {
      setState(() => _isEmojiPanelClosing = true);
    }
    _focusComposer();

    // Safety net for when no keyboard ever shows up (hardware keyboard).
    _emojiPanelCloseTimer?.cancel();
    _emojiPanelCloseTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || token != _emojiPanelCloseToken) return;
      if (_keyboardInsetBottom > 0) return;
      _finishEmojiPanelDismiss();
    });
  }

  // Called when the keyboard stopped moving (or never came). The panel stays
  // behind the keyboard until then, so nothing is rebuilt during the animation.
  // If the keyboard turned out a little shorter than the panel, the panel
  // shrinks to it first so the composer does not step down.
  void _finishEmojiPanelDismiss() {
    if (!mounted || !_isEmojiPanelOpen) return;
    final token = ++_emojiPanelCloseToken;
    _emojiPanelCloseTimer?.cancel();
    _isEmojiPanelOpen = false;
    _isEmojiPanelClosing = false;

    final target = KeyboardHeight.revealAfterSettle(
      keyboard: _keyboardInsetBottom,
      panel: _emojiPanelHeight,
    );
    if (target >= 1.0) {
      _unmountEmojiPanel();
      return;
    }
    _emojiRevealController
        .animateTo(target, duration: const Duration(milliseconds: 120), curve: Curves.easeOut)
        .whenComplete(() {
      if (!mounted || token != _emojiPanelCloseToken || _isEmojiPanelOpen) return;
      _unmountEmojiPanel();
    });
  }

  void _unmountEmojiPanel() {
    _emojiRevealController.value = 0.0;
    _emojiPanelMounted.value = false;
    _cachedEmojiPanel = null;
  }

  // Used by the system back gesture: dismiss the panel without bringing the
  // keyboard back.
  void _closeEmojiPanel() {
    if (!mounted || !_isEmojiPanelOpen) return;
    _wantsKeyboard = false;
    _emojiPanelCloseToken++;
    _emojiPanelCloseTimer?.cancel();
    _focusNode.unfocus();
    setState(() {
      _isEmojiPanelOpen = false;
      _isEmojiPanelClosing = false;
    });
    _unmountEmojiPanel();
  }

  @override
  void dispose() {
    _openAnimation?.removeStatusListener(_onOpenAnimationStatus);
    WidgetsBinding.instance.removeObserver(this);
    if (_chatHandle != null) ChatScreenRegistry.unregister(_chatHandle!);
    _removeReactionOverlay();
    stopVoicePlayer();
    _recordTicker?.cancel();
    cancelVoiceRecording();
    _saveDraft(notifyList: true);

    widget.relayManager.currentlyChattingWith = null;
    NotificationHandler.activeChatPubkey = null;
    widget.relayManager.onMessageReceived = null;
    widget.relayManager.onIncomingMessageSaved = null;

    _floatingDateTimer?.cancel();
    _scrollIdleTimer?.cancel();
    _previewDebounce?.cancel();
    _emojiPanelCloseTimer?.cancel();
    _attachmentPanelCloseTimer?.cancel();
    _keyboardSettleTimer?.cancel();
    _emojiPanelMounted.dispose();
    _emojiRevealController.dispose();
    _attachmentSheetController.dispose();
    _attachmentPanelMounted.dispose();
    _recentMediaScrollController.dispose();
    _recentMediaItems.dispose();
    _recentMediaExpectedCount.dispose();

    _chatMessagesListenable?.removeListener(_handleChatMessagesChanged);
    _chatMessagesListenable = null;
    _chatMessagesListenableKey = null;

    _anchoredController.itemPositions.removeListener(_handlePositionsChanged);
    _anchoredController.dispose();
    _scrollController.dispose();

    _dragOffsetNotifier.dispose();
    _focusNode.removeListener(_handleComposerFocusChanged);
    _focusNode.dispose();
    _messageController.removeListener(_onComposerChanged);
    _messageController.removeListener(_onTextPresenceChanged);
    _messageController.dispose();

    super.dispose();
  }

  /// Marks the cached list stale when this chat's box changes. The room still
  /// rebuilds from [ChatManager.chatMessagesListenable]; this only tells the
  /// list builder that it is worth re-reading the box.
  void _handleChatMessagesChanged() {
    _messagesDirty = true;
  }

  /// Keeps a single listener on the same filtered listenable the list uses, so
  /// writes to this chat mark the cache stale. Rebinds only if the chat key
  /// changes (account switch).
  void _bindChatMessagesListenable(String chatKey) {
    if (_chatMessagesListenableKey == chatKey) return;
    _chatMessagesListenable?.removeListener(_handleChatMessagesChanged);
    _chatMessagesListenable =
        ChatManager.instance.chatMessagesListenable(chatKey);
    _chatMessagesListenable!.addListener(_handleChatMessagesChanged);
    _chatMessagesListenableKey = chatKey;
    _messagesDirty = true;
  }

  void _handlePositionsChanged() {
    if (_isCompensatingScroll) return;

    final positions = _anchoredController.itemPositions.value;
    if (positions.isEmpty) return;

    _isUserScrolling = true;

    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = Timer(const Duration(milliseconds: 120), () {
      _isUserScrolling = false;
    });
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients) return;

    final double viewportHeight = _scrollController.position.viewportDimension;
    if (viewportHeight <= 0) return;

    final bool nearBottom = _scrollController.position.pixels <= 100;
    final bool showButton = !nearBottom && _scrollController.position.pixels > (viewportHeight * 0.2);

    if (nearBottom != _userIsNearBottom || showButton != _showScrollButton) {
      final bool wasAwayFromBottom = !_userIsNearBottom;
      setState(() {
        _userIsNearBottom = nearBottom;
        _showScrollButton = showButton;
      });
      if (nearBottom && wasAwayFromBottom) {
        setState(() => _newMessagesCount = 0);
        _markAllAsRead();
      }
    }
  }

  void _updateFloatingDate() {
    if (_cachedMessages.isEmpty) return;

    final positions = _anchoredController.itemPositions.value;
    if (positions.isEmpty) return;

    int maxIndex = 0;
    int minIndex = _cachedMessages.length;
    for (final p in positions) {
      if (p.index > maxIndex) maxIndex = p.index;
      if (p.index < minIndex) minIndex = p.index;
    }
    if (maxIndex >= _cachedMessages.length) return;

    if (minIndex == 0) {
      _floatingDateTimer?.cancel();
      if (_showFloatingDate) _hideFloatingDate();
      return;
    }

    final label = _getDateLabel(_cachedMessages[maxIndex].timestamp);

    if (label != _floatingDate || !_showFloatingDate) {
      setState(() {
        _floatingDate = label;
        _showFloatingDate = true;
      });
    }

    _floatingDateTimer?.cancel();
    _floatingDateTimer = Timer(
      const Duration(milliseconds: 1500),
      _hideFloatingDate,
    );
  }

  void _hideFloatingDate() {
    if (!mounted || !_showFloatingDate) return;
    setState(() => _showFloatingDate = false);
  }

  void _maybeAutoScroll({bool force = false}) {
    if (!_anchoredController.isAttached) return;
    if (_isUserScrolling && !force) return;

    if (force || _userIsNearBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_anchoredController.isAttached) return;
        _scrollToBottom(force: force);
      });
    }
  }

  void _scrollToMessage(String? messageId) {
    if (messageId == null) return;
    if (!_anchoredController.isAttached) return;
    if (_cachedMessages.isEmpty) return;

    final index = _cachedMessages.indexWhere((m) => m.id == messageId);
    if (index == -1) return;

    _anchoredController.animateToIndex(
      index,
      alignment: 0.3,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );

    setState(() => _highlightedIds.add(messageId));
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _highlightedIds.remove(messageId));
    });
  }

  void _scrollToBottom({bool force = false}) {
    if (!_anchoredController.isAttached) return;
    setState(() => _newMessagesCount = 0);
    _markAllAsRead();
    _anchoredController.animateToIndex(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _markAllAsRead() async {
    if (!mounted) return;
    if (_isMarkingRead) {
      _markReadAgain = true;
      return;
    }
    _isMarkingRead = true;
    final peerPubkey = widget.contact.pubkey;

    try {
      do {
        _markReadAgain = false;

        // Marks the whole history read in one storage batch and returns only
        // the newest few ids that deserve a receipt. Older history must not
        // be acknowledged: each receipt is a NIP-17 wrap on the UI isolate.
        // `_suppressChatRebuild` keeps the open room from rebuilding once per
        // status write; a single rebuild follows below.
        _suppressChatRebuild = true;
        final List<String> toAck;
        try {
          toAck = await ChatManager.instance
              .markIncomingAsRead(peerPubkey: peerPubkey);
        } finally {
          _suppressChatRebuild = false;
        }

        for (final id in toAck) {
          if (!mounted) break;
          try {
            await widget.relayManager.sendReceipt(id, peerPubkey, 'read');
          } catch (e) {
            DebugLogger.log('[Chat] sendReceipt failed | $e', type: 'ERROR');
          }
        }

        await ChatManager.instance.clearUnreadCount(peerPubkey);
        if (mounted) setState(() {});
      } while (_markReadAgain && mounted);
    } catch (e) {
      DebugLogger.log('[Chat] markAllAsRead failed | $e', type: 'ERROR');
    } finally {
      _isMarkingRead = false;
      _suppressChatRebuild = false;
    }
  }

  void _onComposerChanged() {
    if (!AppSettings.instance.linkPreviewsEnabled) {
      if (_composerPreview != null) setState(() => _composerPreview = null);
      return;
    }

    final url = LinkPreviewService.extractFirstUrl(_messageController.text);
    if (url == _composerUrl) return;

    _composerUrl = url;
    _previewDebounce?.cancel();

    if (url == null) {
      _dismissedUrl = null;
      if (_composerPreview != null) setState(() => _composerPreview = null);
      return;
    }

    if (_composerPreview != null && _composerPreview!.url != url) {
      setState(() => _composerPreview = null);
    }
    if (url == _dismissedUrl) return;

    _previewDebounce = Timer(const Duration(milliseconds: 600), () async {
      final data = await LinkPreviewService.instance.fetch(url);
      if (!mounted || _composerUrl != url || url == _dismissedUrl) return;
      setState(() => _composerPreview = data);
    });
  }

  void _onTextPresenceChanged() {
    final has = _messageController.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
    _scheduleDraftSave();
  }

  /// Restores the text before the composer asks for the caret, with the caret
  /// at the end so reopening a draft feels like continuing the same message.
  void _restoreDraft() {
    final draft = ChatDrafts.read(widget.contact.pubkey);
    if (draft == null) return;
    _messageController.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
    _hasText = true;
  }

  void _scheduleDraftSave() {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(
      const Duration(milliseconds: 400),
      () => _saveDraft(),
    );
  }

  void _saveDraft({bool notifyList = false}) {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    ChatDrafts.write(
      widget.contact.pubkey,
      _messageController.text,
      notify: notifyList,
    );
  }

  bool get _callBusy {
    final s = CallManager.instance.callStateNotifier.value;
    return s != CallState.idle && s != CallState.ending && s != CallState.error;
  }

  void _showHint(String text) {
    if (!mounted) return;
    ChatmeToast.show(text);
  }

  Future<void> _startRecording() async {
    if (kIsWeb || _isRecording) return;
    if (_callBusy) {
      _showHint('Finish the call before recording');
      return;
    }
    stopVoicePlayer();
    final result = await voiceRecorder.start();
    if (!mounted) {
      await voiceRecorder.cancel();
      return;
    }
    switch (result) {
      case StartResult.started:
        setState(() => _isRecording = true);
        _recordTicker?.cancel();
        _recordTicker = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (mounted) setState(() {});
        });
      case StartResult.noPermission:
        _showHint('Allow microphone access to record voice notes');
      case StartResult.failed:
        _showHint('Could not start recording');
      case StartResult.alreadyRecording:
        break;
    }
  }

  void _endRecordingUi() {
    _recordTicker?.cancel();
    _recordTicker = null;
    if (mounted) setState(() => _isRecording = false);
  }

  Future<void> _cancelRecording() async {
    _endRecordingUi();
    await voiceRecorder.cancel();
  }

  void _toggleAttachmentPanel() {
    if (kIsWeb) return;
    if (_isAttachmentPanelOpen) {
      if (_attachmentPanelExpanded) {
        _collapseAttachmentPanel();
      } else {
        _closeAttachmentPanel();
        // The panel is gone, but the composer should keep its caret without
        // asking the keyboard to come back.
        _restoreComposerCaretSilently(allowWithoutPanel: true);
      }
      return;
    }

    if (_isEmojiPanelOpen) _closeEmojiPanel();
    _wantsKeyboard = false;
    _focusNode.unfocus();

    _attachmentPanelCloseToken++;
    _attachmentPanelCloseTimer?.cancel();
    _attachmentPanelMounted.value = true;
    setState(() {
      _isAttachmentPanelOpen = true;
      _isAttachmentPanelClosing = false;
      _attachmentPanelExpanded = false;
      _attachmentPanelExpandedHeight = 0;
      _attachmentSheetController.value = 0.0;
      final height = _emojiHeightForOpening();
      _emojiPanelHeight = height;
      _attachmentPanelHeight = height;
      if (!_recentMediaLoadStarted) _recentMediaExpectedCount.value = 6;
    });

    _startRecentMediaLoadIfNeeded();
    _restoreComposerCaretSilently();
  }

  void _expandAttachmentPanel() {
    if (!_isAttachmentPanelOpen || _attachmentPanelExpanded) return;
    final screenHeight = _readScreenSize().height;
    final expanded = math.min(
      screenHeight * 0.82,
      screenHeight - 140,
    );
    if (expanded <= _attachmentPanelHeight) return;
    setState(() {
      _attachmentPanelExpanded = true;
      _attachmentPanelExpandedHeight = expanded.toDouble();
    });
    _attachmentSheetController.animateTo(
      1.0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _collapseAttachmentPanel() {
    if (!_isAttachmentPanelOpen || !_attachmentPanelExpanded) return;
    setState(() => _attachmentPanelExpanded = false);
    _attachmentSheetController.animateTo(
      0.0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _closeAttachmentPanel() {
    if (!_isAttachmentPanelOpen) return;
    _attachmentPanelCloseToken++;
    _attachmentPanelCloseTimer?.cancel();
    _attachmentPanelCloseTimer = null;
    _attachmentSheetController.value = 0.0;
    setState(() {
      _isAttachmentPanelOpen = false;
      _isAttachmentPanelClosing = false;
      _attachmentPanelExpanded = false;
      _attachmentPanelExpandedHeight = 0;
    });
    _attachmentPanelMounted.value = false;
    _wantsKeyboard = false;
    _focusNode.unfocus();
  }

  // The field was tapped while the media panel owned the dock. Keep the panel
  // mounted (and the dock tall) until the keyboard has actually arrived, then
  // unmount it: the same shape as the emoji -> keyboard hand-off.
  //
  // [fromTap] matters because TextField's own tap handler already calls
  // requestKeyboard() before onTap runs. When the field is focused (the caret
  // is kept by the panel) that opens the IME without a focus change, so
  // unfocusing here would hide it and open a visible second keyboard.
  void _openKeyboardFromAttachmentPanel({bool fromTap = false}) {
    if (!mounted) return;
    if (!_isAttachmentPanelOpen) {
      _focusComposer();
      return;
    }
    if (_isAttachmentPanelClosing) {
      _focusComposer();
      return;
    }

    final token = ++_attachmentPanelCloseToken;
    _attachmentSheetController.value = 0.0;
    setState(() {
      _isAttachmentPanelClosing = true;
      _attachmentPanelExpanded = false;
      _attachmentPanelExpandedHeight = 0;
    });
    _wantsKeyboard = true;

    if (!_focusNode.hasFocus) {
      _focusNode.allowKeyboardOnNextFocus();
      _focusNode.requestFocus();
    } else if (!fromTap) {
      // A focus gained without the tap already asking for the IME needs the
      // fresh focus change the custom node requires before it lets it open.
      _focusNode.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || token != _attachmentPanelCloseToken) return;
        if (_wantsKeyboard) _focusNode.allowKeyboardOnNextFocus();
        _focusNode.requestFocus();
      });
    }

    // Safety net for when no keyboard ever shows up (hardware keyboard).
    _attachmentPanelCloseTimer?.cancel();
    _attachmentPanelCloseTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || token != _attachmentPanelCloseToken) return;
      if (_keyboardInsetBottom > 0) return;
      _finishAttachmentPanelDismiss();
    });
  }

  // Called once the keyboard stopped moving (or never came). Until then the
  // panel keeps the dock at its height, so the composer does not move.
  void _finishAttachmentPanelDismiss() {
    if (!mounted || !_isAttachmentPanelOpen) return;
    _attachmentPanelCloseToken++;
    _attachmentPanelCloseTimer?.cancel();
    _attachmentPanelCloseTimer = null;
    _attachmentSheetController.value = 0.0;
    setState(() {
      _isAttachmentPanelOpen = false;
      _isAttachmentPanelClosing = false;
      _attachmentPanelExpanded = false;
      _attachmentPanelExpandedHeight = 0;
    });
    _attachmentPanelMounted.value = false;
  }

  Future<void> _startRecentMediaLoadIfNeeded() async {
    if (_recentMediaLoadStarted) return;
    _recentMediaLoadStarted = true;
    _recentMediaLoading = true;
    try {
      final items = await _recentMediaRepository.loadPreview(
        page: 0,
        limit: RecentMediaRepository.defaultLimit,
      );
      if (!mounted) return;
      _recentMediaPage = 1;
      _recentMediaItems.value = items;
      _recentMediaExpectedCount.value = items.length;
      _recentMediaReachedEnd =
          items.length < RecentMediaRepository.defaultLimit;
    } catch (e) {
      DebugLogger.log('[Media] Recent media failed | $e', type: 'ERROR');
      if (!mounted) return;
      _recentMediaItems.value = const <RecentMediaItem>[];
      _recentMediaExpectedCount.value = 0;
    } finally {
      _recentMediaLoading = false;
    }
  }

  Future<void> _loadMoreRecentMediaIfNeeded() async {
    if (_recentMediaLoading || _recentMediaReachedEnd) return;
    _recentMediaLoading = true;
    try {
      final items = await _recentMediaRepository.loadPreview(
        page: _recentMediaPage,
        limit: RecentMediaRepository.defaultLimit,
      );
      if (!mounted) return;
      if (items.isEmpty) {
        _recentMediaReachedEnd = true;
        return;
      }
      final merged = <RecentMediaItem>[
        ..._recentMediaItems.value,
        ...items,
      ];
      _recentMediaPage++;
      _recentMediaItems.value = merged;
      _recentMediaExpectedCount.value = merged.length;
      if (items.length < RecentMediaRepository.defaultLimit) {
        _recentMediaReachedEnd = true;
      }
    } catch (e) {
      DebugLogger.log('[Media] Recent media load more failed | $e', type: 'ERROR');
    } finally {
      _recentMediaLoading = false;
    }
  }

  void _openCameraFromAttachmentPanel() {
    _closeAttachmentPanel();
    _pickImage(ImageSource.camera);
  }

  void _openGalleryFromAttachmentPanel() {
    _closeAttachmentPanel();
    _pickImage(ImageSource.gallery);
  }

  void _sendMediaFromAttachmentPanel(RecentMediaItem item) {
    _closeAttachmentPanel();
    _sendRecentMedia(item);
  }

  Future<void> _sendRecentMedia(RecentMediaItem item) async {
    try {
      if (item.isVideo) {
        final path = await item.loadPath();
        if (!mounted) return;
        await _openVideoPreparation(path, item.mimeType);
        return;
      }

      final bytes = await item.loadBytes();
      if (!mounted) return;
      await _sendImageBytes(bytes);
    } on ImagePrepareException catch (e) {
      _showHint(e.message);
    } catch (e) {
      DebugLogger.log('[Image] Recent media failed | $e', type: 'ERROR');
      _showHint('Could not open the photo');
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    if (kIsWeb) return;
    try {
      // Camera opens the OS camera; the Gallery tile opens the OS picker.
      final picked = source == ImageSource.camera
          ? await ImagePicker().pickImage(source: source)
          : await ImagePicker().pickMedia();
      if (picked == null || !mounted) return;

      if (videoMimeTypeFor(picked.path, picked.mimeType) != null) {
        await _openVideoPreparation(picked.path, picked.mimeType);
        return;
      }

      final imageBytes = await picked.readAsBytes();
      if (!mounted) return;
      await _sendImageBytes(imageBytes);
    } on ImagePrepareException catch (e) {
      _showHint(e.message);
    } catch (e) {
      DebugLogger.log('[Image] Pick failed | $e', type: 'ERROR');
      _showHint('Could not open the photo');
    }
  }

  Future<void> _openVideoPreparation(String path, String? mimeType) async {
    final videoType = videoMimeTypeFor(path, mimeType);
    if (videoType == null) return;
    final trimmedPath = await ChatVideoTrimPage.open(context, path);
    if (trimmedPath == null || !mounted) return;
    final trimmedType = videoMimeTypeFor(trimmedPath, null) ?? videoType;
    await _sendPickedVideo(trimmedPath, trimmedType);
  }

  Future<void> _sendImageBytes(Uint8List imageBytes) async {
    final croppedBytes = await ChatImageCropPage.open(context, imageBytes);
    if (croppedBytes == null || !mounted) return;

    final prepared = await prepareImage(croppedBytes);
    if (!mounted) return;

    final replyId = _replyingTo?.id;
    final replyContent = _replyingTo?.plaintext;
    final replySenderPubkey = _replyingTo?.senderPubkey;
    if (mounted) setState(() => _replyingTo = null);

    ChatManager.sendImage(
      image: prepared,
      receiverPubkey: widget.contact.pubkey,
      relayManager: widget.relayManager,
      replyToId: replyId,
      replyToContent: replyContent,
      replyToSenderPubkey: replySenderPubkey,
    ).catchError((Object e) {
      DebugLogger.log('[Image] Send failed | $e', type: 'ERROR');
    });
    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) _maybeAutoScroll(force: true);
    });
  }

  /// Sends a video picked from the gallery. The length and size are read with
  /// the player; when the file cannot be opened, it is still sent, just without
  /// a duration and a size on the bubble.
  Future<void> _sendPickedVideo(String path, String mimeType) async {
    try {
      final metadata = await readVideoMetadata(path);
      if (!mounted) return;

      final replyId = _replyingTo?.id;
      final replyContent = _replyingTo?.plaintext;
      final replySenderPubkey = _replyingTo?.senderPubkey;
      setState(() => _replyingTo = null);

      ChatManager.sendVideo(
        pickedPath: path,
        mimeType: mimeType,
        seconds: metadata?.seconds ?? 0,
        width: metadata?.width,
        height: metadata?.height,
        receiverPubkey: widget.contact.pubkey,
        relayManager: widget.relayManager,
        replyToId: replyId,
        replyToContent: replyContent,
        replyToSenderPubkey: replySenderPubkey,
      ).catchError((Object e) {
        DebugLogger.log('[Video] Send failed | $e', type: 'ERROR');
      });
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _maybeAutoScroll(force: true);
      });
    } catch (e) {
      DebugLogger.log('[Video] Pick failed | $e', type: 'ERROR');
      if (mounted) _showHint('Could not open the video');
    }
  }

  Future<void> _sendRecording() async {
    if (!_isRecording) return;
    _endRecordingUi();
    final voice = await voiceRecorder.finish();
    if (voice == null) {
      _showHint('Recording was too short');
      return;
    }

    final replyId = _replyingTo?.id;
    final replyContent = _replyingTo?.plaintext;
    final replySenderPubkey = _replyingTo?.senderPubkey;
    if (mounted) setState(() => _replyingTo = null);

    ChatManager.sendVoiceNote(
      recordedPath: voice.path,
      seconds: voice.seconds,
      waveform: voice.waveform,
      receiverPubkey: widget.contact.pubkey,
      relayManager: widget.relayManager,
      replyToId: replyId,
      replyToContent: replyContent,
      replyToSenderPubkey: replySenderPubkey,
    ).catchError((Object e) {
      DebugLogger.log('[Voice] Send failed | $e', type: 'ERROR');
    });
    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) _maybeAutoScroll(force: true);
    });
  }

  Widget _buildRecordingBar(Color accentColor, Color onAccentColor, Color textColor) {
    final elapsed = voiceRecorder.elapsed;
    final blinkOn = (elapsed.inMilliseconds ~/ 500).isEven;
    return SizedBox(
      height: _composerBarHeight,
      child: Row(
        children: [
          const SizedBox(width: 16),
          AnimatedOpacity(
            opacity: blinkOn ? 1 : 0.25,
            duration: const Duration(milliseconds: 200),
            child: Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            DurationUtils.formatClock(elapsed.inSeconds),
            style: TextStyle(
              color: textColor,
              fontSize: 15,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ValueListenableBuilder<List<double>>(
              valueListenable: voiceRecorder.liveWaveform,
              builder: (context, samples, _) {
                return LiveVoiceWaveformBars(
                  samples: samples,
                  color: accentColor,
                  height: 28,
                );
              },
            ),
          ),
          // TextButton has 8px internal horizontal padding, so 2 + 8 matches
          // the 10px gap between the timer and the waveform on the left.
          const SizedBox(width: 2),
          TextButton(
            onPressed: _cancelRecording,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'CANCEL',
              style: TextStyle(
                color: accentColor,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 6),
            child: GestureDetector(
              onTap: _sendRecording,
              child: Container(
                height: _composerSendSize,
                width: _composerSendSize,
                decoration: BoxDecoration(color: accentColor, shape: BoxShape.circle),
                child: Center(
                  child: Icon(Icons.send_rounded, color: onAccentColor, size: 20),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _dismissComposerPreview() {
    _dismissedUrl = _composerUrl;
    setState(() => _composerPreview = null);
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;

    final contactsBox = Hive.box<Contact>('contacts');
    if (!contactsBox.containsKey(widget.contact.pubkey)) {
      final newContact = Contact(
        pubkey: widget.contact.pubkey,
        name: widget.contact.name,
        isSaved: false,
        lastChatTime: DateTime.now().millisecondsSinceEpoch,
        lastMessage: text,
        unreadCount: 0,
        globalId: widget.contact.globalId,
      );
      await contactsBox.put(widget.contact.pubkey, newContact);
      DebugLogger.log('[Chat] Temporary contact registered: ${widget.contact.name}', type: 'DATABASE');
    }

    final replyId = _replyingTo?.id;
    final replyContent = _replyingTo?.plaintext;
    final replySenderPubkey = _replyingTo?.senderPubkey;

    _draftSaveTimer?.cancel();
    ChatDrafts.clear(widget.contact.pubkey);
    _messageController.clear();
    setState(() {
      _isSending = true;
      _replyingTo = null;
    });

    final myPubkey = AppSettings.instance.myPubkey;
    final receiver = widget.contact.pubkey;
    final chatKey = ChatManager.instance.getChatKey(myPubkey, receiver);
    final messageTs = DateTime.now().millisecondsSinceEpoch;
    final tempId = newTempId(messageTs);

    final tempMessage = ChatMessage(
      id: tempId,
      localId: tempId,
      senderPubkey: myPubkey,
      receiverPubkey: receiver,
      content: '',
      plaintext: text,
      timestamp: messageTs,
      status: 'sending',
      chatKey: chatKey,
      replyToId: replyId,
      replyToContent: replyContent,
      replyToSenderPubkey: replySenderPubkey,
    );

    try {
      await ChatManager.instance.saveMessage(tempMessage);
      _maybeAutoScroll(force: true);

      final event = await widget.relayManager.sendMessage(
        receiverPubkey: receiver,
        plaintext: text,
        replyToId: replyId,
        replyToContent: replyContent,
        messageTimestampMs: messageTs,
      );

      await ChatManager.instance.updateMessageIdAndStatus(
        tempId,
        event['rumorId'].toString(),
        'sending',
        chatKey,
        newContent: (event['giftWrap'] as Map<String, dynamic>)['content'].toString(),
        newGiftWrapId: event['giftWrapId'].toString(),
      );

      _maybeAutoScroll(force: true);
    } catch (e) {
      await ChatManager.instance.markMessagePending(tempId, chatKey);
      DebugLogger.log('[Chat] Message queued for offline delivery', type: 'INFO');
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _showReactionPopup(BuildContext context, Offset tapPosition, ChatMessage message) {
    _removeReactionOverlay();

    final isMe = message.senderPubkey == AppSettings.instance.myPubkey;
    final canReply = canReplyTo(message);

    _reactionOverlayEntry = OverlayEntry(
      builder: (context) {
        return ChatReactionPopup(
          message: message,
          tapPosition: tapPosition,
          isMe: isMe,
          canReply: canReply,
          onReaction: (emoji) => _handleReaction(message, emoji),
          onMoreReactions: () => _openAllReactionsSheet(message),
          onReply: () => _startReply(message),
          onCopy: () {
            Clipboard.setData(ClipboardData(text: message.plaintext));
            HapticFeedback.mediumImpact();
          },
          onDelete: () => _confirmDeleteMessage(message),
          onDismiss: _removeReactionOverlay,
        );
      },
    );

    Overlay.of(context).insert(_reactionOverlayEntry!);
  }

  Future<void> _confirmDeleteMessage(ChatMessage message) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete for me',
      message:
      'This removes the message from this device only. The other person keeps their copy.',
      confirmLabel: 'Delete',
    );
    if (confirmed && mounted) {
      await ChatManager.instance.deleteMessageForMe(message.id, message.chatKey);
      if (mounted) setState(() {});
    }
  }

  Future<void> _handleReaction(ChatMessage targetMessage, String emoji) async {
    HapticFeedback.lightImpact();

    try {
      final chatKey = targetMessage.chatKey;
      final targetId = targetMessage.id;

      final before = ChatManager.instance.getMessageByIdSync(targetId, chatKey);
      if (before == null) return;

      final bool isMessageReady =
          (before.status == 'sent' || before.status == 'read') &&
              !targetId.startsWith('temp_') &&
              !targetId.startsWith('pending_');

      await ChatManager.instance.setMessageReaction(
        chatKey: chatKey,
        messageId: targetId,
        reactorPubkey: AppSettings.instance.myPubkey,
        emoji: emoji,
      );

      if (isMessageReady) {
        try {
          await widget.relayManager.sendReaction(
            messageId: targetId,
            receiverPubkey: widget.contact.pubkey,
            targetAuthorPubkey: targetMessage.senderPubkey,
            emoji: emoji,
          );
        } catch (e) {
          DebugLogger.log('[Reaction] sendReaction failed | $e', type: 'ERROR');
        }
      }

      if (mounted) setState(() {});
    } catch (e) {
      DebugLogger.log('[Reaction] Handle failed | $e', type: 'ERROR');
    }
  }

  Future<void> _openAllReactionsSheet(ChatMessage message) async {
    FocusScope.of(context).unfocus();
    _removeReactionOverlay();

    final chosenEmoji = await showChatReactionPicker(context);
    if (chosenEmoji != null && chosenEmoji.isNotEmpty) {
      await _handleReaction(message, chosenEmoji);
    }
  }

  void _removeReactionOverlay() {
    if (_reactionOverlayEntry != null) {
      _reactionOverlayEntry!.remove();
      _reactionOverlayEntry = null;
    }
  }

  String _getDateLabel(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();

    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final check = DateTime(date.year, date.month, date.day);

    if (check == today) return "Today";
    if (check == yesterday) return "Yesterday";
    if (now.difference(date).inDays < 7) {
      return DateFormat('EEEE').format(date);
    }
    return DateFormat('MMMM d, yyyy').format(date);
  }

  String _getReplyName(String senderPubkey) {
    if (senderPubkey == AppSettings.instance.myPubkey) return "You";
    final contactsBox = Hive.box<Contact>('contacts');
    final c = contactsBox.get(senderPubkey);
    if (c != null) return AppSettings.getContactDisplayName(c);
    return AppSettings.formatDisplayName(senderPubkey);
  }

  String _resolveReplySenderPubkey(ChatMessage message) {
    final replyId = message.replyToId;
    if (replyId != null) {
      final i = _cachedMessages.indexWhere((m) => m.id == replyId);
      if (i != -1) return _cachedMessages[i].senderPubkey;
    }
    return message.replyToSenderPubkey ?? message.senderPubkey;
  }

  @override
  Widget build(BuildContext context) {
    final contactsBox = Hive.box<Contact>('contacts');
    final currentContact = contactsBox.get(widget.contact.pubkey) ?? widget.contact;
    String displayName = AppSettings.getContactDisplayName(currentContact);

    final chatKey = ChatManager.instance.getChatKey(AppSettings.instance.myPubkey, widget.contact.pubkey);
    _bindChatMessagesListenable(chatKey);

    const headerColor = ChatmeColors.surfaceRaised;
    const headerTextColor = ChatmeColors.textPrimary;
    const accentColor = ChatmeColors.accentPrimary;
    final topOverlayInset = MediaQuery.paddingOf(context).top +
        _floatingHeaderTopGap +
        _floatingHeaderHeight +
        _floatingHeaderBottomGap;

    return Scaffold(
      backgroundColor: ChatmeColors.backgroundPrimary,
      resizeToAvoidBottomInset: false,
      body: LayoutBuilder(
        builder: (context, constraints) {
          return PopScope(
            canPop: !_isAttachmentPanelOpen && !_isEmojiPanelOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_isAttachmentPanelOpen) {
                if (_attachmentPanelExpanded) {
                  _collapseAttachmentPanel();
                } else {
                  _closeAttachmentPanel();
                }
              } else if (_isEmojiPanelOpen) {
                _closeEmojiPanel();
              }
            },
            child: AnimatedBuilder(
              animation: _attachmentSheetController,
              builder: (context, _) {
                final sheetT = _attachmentSheetController.value;
                final sheetVisible = _attachmentPanelMounted.value &&
                    (_attachmentPanelExpanded || sheetT > 0);
                final expandedHeight = math.min(
                  _attachmentPanelExpandedHeight,
                  constraints.maxHeight,
                );
                final sheetHeight = math.max(
                  _attachmentPanelHeight,
                  _attachmentPanelHeight +
                      (expandedHeight - _attachmentPanelHeight) * sheetT,
                );
                return Stack(
                  children: [
                    Column(
                      children: [
                        Expanded(
                          child: ChatComposerLayout(
                            composer: KeyedSubtree(
                              key: const ValueKey('chat-composer-dock'),
                              child: _buildComposerDock(),
                            ),
                            builder: (context, bottomInset) {
                              return LayoutBuilder(
                                builder: (context, constraints) {
                                  return Stack(
                                    children: [
                                      ValueListenableBuilder(
                                        // Filtered listenable: only writes to THIS chat rebuild the
                                        // room. A plain box listenable would rebuild it for every
                                        // message saved anywhere (e.g. a full restore backlog).
                                        valueListenable: ChatManager.instance.chatMessagesListenable(chatKey),
                                        builder: (context, Box<ChatMessage> box, _) {
                                          if (_suppressChatRebuild &&
                                              _lastChatListWidget != null &&
                                              _lastChatListBottomInset == bottomInset) {
                                            return _lastChatListWidget!;
                                          }
                                          _lastChatListBottomInset = bottomInset;

                                          // Re-read the box only when this chat
                                          // actually changed. The keyboard
                                          // animation changes [bottomInset]
                                          // every frame and must not pay for a
                                          // full box scan and sort each time.
                                          if (_messagesDirty) {
                                            final List<ChatMessage> messages =
                                                ChatManager.instance.messagesForChatSync(chatKey);
                                            messages.sort((a, b) => b.timestamp.compareTo(a.timestamp));
                                            _cachedMessages = messages;
                                            _messagesDirty = false;
                                          }

                                          final int newCount = _cachedMessages.length;
                                          if (_previousMessageCount >= 0 && newCount > _previousMessageCount) {
                                            final int delta = newCount - _previousMessageCount;
                                            if (!_userIsNearBottom) {
                                              if (_anchoredController.isAttached) {
                                                _isCompensatingScroll = true;
                                                _anchoredController.itemsInsertedAbove(delta);

                                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                                  if (mounted) {
                                                    _isCompensatingScroll = false;
                                                    _handlePositionsChanged();
                                                  }
                                                });
                                              }
                                            }
                                          }
                                          _previousMessageCount = newCount;

                                          if (_cachedMessages.isEmpty) {
                                            return _lastChatListWidget = Padding(
                                              padding: EdgeInsets.only(
                                                top: topOverlayInset,
                                                bottom: bottomInset,
                                              ),
                                              child: _buildEmptyState(),
                                            );
                                          }

                                          return _lastChatListWidget = Stack(
                                            alignment: Alignment.topCenter,
                                            children: [
                                              NotificationListener<ScrollNotification>(
                                                onNotification: (notification) {
                                                  if (notification is ScrollUpdateNotification ||
                                                      notification is ScrollStartNotification) {
                                                    _updateFloatingDate();
                                                  }
                                                  return false;
                                                },
                                                child: AnchoredList.builder(
                                                  key: const ValueKey('chat-message-list'),
                                                  controller: _anchoredController,
                                                  scrollController: _scrollController,
                                                  itemCount: _cachedMessages.length,
                                                  reverse: true,
                                                  physics: const ClampingScrollPhysics(),
                                                  // The list runs to the top/bottom edges so
                                                  // messages pass behind the floating header and
                                                  // composer. Top inset keeps the oldest visible
                                                  // message clear of the header on first layout.
                                                  padding: EdgeInsets.fromLTRB(
                                                    _listSidePadding,
                                                    _listEdgeGap + topOverlayInset,
                                                    _listSidePadding,
                                                    0,
                                                  ),
                                                  itemBuilder: (context, index) {
                                                    final message = _cachedMessages[index];
                                                    double topPadding = 1;

                                                    if (index < _cachedMessages.length - 1) {
                                                      final nextMessage = _cachedMessages[index + 1];
                                                      if (message.senderPubkey != nextMessage.senderPubkey) {
                                                        topPadding = 8;
                                                      }
                                                    }

                                                    bool showDateDivider = false;
                                                    if (index == _cachedMessages.length - 1) {
                                                      showDateDivider = true;
                                                    } else {
                                                      final nextMessage = _cachedMessages[index + 1];
                                                      final date = DateTime.fromMillisecondsSinceEpoch(message.timestamp);
                                                      final prevDate = DateTime.fromMillisecondsSinceEpoch(nextMessage.timestamp);
                                                      if (date.day != prevDate.day || date.month != prevDate.month || date.year != prevDate.year) {
                                                        showDateDivider = true;
                                                      }
                                                    }

                                                    return Column(
                                                      key: ValueKey('chat-message-item-${message.id}'),
                                                      children: [
                                                        if (showDateDivider) _buildDateDivider(_getDateLabel(message.timestamp)),
                                                        Padding(
                                                          padding: EdgeInsets.only(top: topPadding),
                                                          child: MessageHighlight(
                                                            highlighted: _highlightedIds.contains(message.id),
                                                            color: accentColor.withAlpha(56),
                                                            bleed: _listSidePadding,
                                                            bottomInset: MessageBubble.bottomGap(message.reactions.isNotEmpty),
                                                            child: message.senderPubkey == AppSettings.instance.myPubkey
                                                                ? _wrapMyDismissible(message)
                                                                : _wrapTheirDismissible(message),
                                                          ),
                                                        ),
                                                        // The composer overlays this item. Reserving
                                                        // its height plus the usual gap below the
                                                        // newest bubble keeps the bubble exactly where
                                                        // it sat before the composer became an overlay.
                                                        if (index == 0)
                                                          SizedBox(
                                                            height: bottomInset,
                                                          ),
                                                      ],
                                                    );
                                                  },
                                                ),
                                              ),
                                              Positioned(
                                                top: 0,
                                                left: 0,
                                                right: 0,
                                                height: topOverlayInset,
                                                child: IgnorePointer(
                                                  child: DecoratedBox(
                                                    key: const ValueKey('chat-top-scrim'),
                                                    decoration: BoxDecoration(
                                                      gradient: LinearGradient(
                                                        begin: Alignment.topCenter,
                                                        end: Alignment.bottomCenter,
                                                        colors: [
                                                          Colors.black.withAlpha(_chatScrimAlpha),
                                                          Colors.black.withAlpha(0),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              AnimatedOpacity(
                                                duration: const Duration(milliseconds: 200),
                                                opacity: _showFloatingDate ? 1.0 : 0.0,
                                                child: Container(
                                                  margin: EdgeInsets.only(top: topOverlayInset + 4),
                                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                                  decoration: BoxDecoration(
                                                    color: ChatmeColors.surfaceOverlay,
                                                    borderRadius: BorderRadius.circular(12),
                                                    boxShadow: [
                                                      BoxShadow(color: Colors.black.withAlpha(25), blurRadius: 4, offset: const Offset(0, 2))
                                                    ],
                                                  ),
                                                  child: Text(
                                                    _floatingDate,
                                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ChatmeColors.accentPrimary),
                                                  ),
                                                ),
                                              ),
                                              if (_showScrollButton)
                                                Positioned(
                                                  bottom: bottomInset + 20,
                                                  right: 16,
                                                  child: GestureDetector(
                                                    key: const ValueKey('chat-scroll-to-bottom'),
                                                    onTap: () => _scrollToBottom(),
                                                    child: Stack(
                                                      clipBehavior: Clip.none,
                                                      children: [
                                                        Container(
                                                          width: 38,
                                                          height: 38,
                                                          decoration: BoxDecoration(
                                                            color: ChatmeColors.surfaceOverlay,
                                                            shape: BoxShape.circle,
                                                            border: Border.all(
                                                              color: ChatmeColors.borderSubtle,
                                                              width: 0.5,
                                                            ),
                                                            boxShadow: [
                                                              BoxShadow(
                                                                color: Colors.black.withAlpha(20),
                                                                blurRadius: 4,
                                                                offset: const Offset(0, 2),
                                                              )
                                                            ],
                                                          ),
                                                          child: const Icon(
                                                            Icons.keyboard_arrow_down_rounded,
                                                            color: ChatmeColors.textSecondary,
                                                            size: 24,
                                                          ),
                                                        ),
                                                        if (_newMessagesCount > 0)
                                                          Positioned(
                                                            right: -2,
                                                            top: -2,
                                                            child: Container(
                                                              padding: const EdgeInsets.all(4),
                                                              constraints: const BoxConstraints(
                                                                minWidth: 20,
                                                                minHeight: 20,
                                                              ),
                                                              decoration: const BoxDecoration(
                                                                color: Colors.red,
                                                                shape: BoxShape.circle,
                                                              ),
                                                              child: Center(
                                                                child: Text(
                                                                  _newMessagesCount > 99 ? '99+' : '$_newMessagesCount',
                                                                  style: const TextStyle(
                                                                    color: Colors.white,
                                                                    fontSize: 10,
                                                                    fontWeight: FontWeight.bold,
                                                                  ),
                                                                  textAlign: TextAlign.center,
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _buildFloatingHeader(
                        displayName: displayName,
                        headerColor: headerColor,
                        headerTextColor: headerTextColor,
                      ),
                    ),
                    if (sheetVisible)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: sheetHeight,
                        child: _buildExpandedAttachmentSheet(sheetT),
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildFloatingHeader({
    required String displayName,
    required Color headerColor,
    required Color headerTextColor,
  }) {
    final top = MediaQuery.paddingOf(context).top + _floatingHeaderTopGap;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _floatingHeaderHorizontal,
        top,
        _floatingHeaderHorizontal,
        0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _floatingHeaderHeight,
            child: Row(
              children: [
                _buildHeaderCircleButton(
                  key: const ValueKey('chat-header-back'),
                  color: headerColor,
                  onTap: () => Navigator.pop(context),
                  child: Icon(
                    Icons.arrow_back_ios_rounded,
                    color: headerTextColor,
                    size: 21,
                  ),
                ),
                const SizedBox(width: _floatingHeaderItemGap),
                Expanded(
                  child: _buildHeaderCapsule(
                    key: const ValueKey('chat-header-profile'),
                    color: headerColor,
                    onTap: _openContactProfile,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        UserAvatar(
                          pubkey: widget.contact.pubkey,
                          name: displayName,
                          radius: 22,
                          relayManager: widget.relayManager,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: headerTextColor,
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: _floatingHeaderItemGap),
                _buildHeaderCapsule(
                  key: const ValueKey('chat-header-calls'),
                  color: headerColor,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeaderAction(
                        key: const ValueKey('chat-header-video-call'),
                        onTap: () => _startCall(mediaType: CallMediaType.video),
                        child: Icon(
                          Icons.videocam_outlined,
                          color: headerTextColor,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 2),
                      _buildHeaderAction(
                        key: const ValueKey('chat-header-voice-call'),
                        onTap: () => _startCall(),
                        child: Icon(
                          Icons.phone_outlined,
                          color: headerTextColor,
                          size: 25,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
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
                padding: const EdgeInsets.only(top: 8),
                child: CallFloatingBar(relay: widget.relayManager),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderCircleButton({
    required Key key,
    required Color color,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Material(
      key: key,
      color: color,
      shape: const CircleBorder(),
      elevation: 1.5,
      shadowColor: Colors.black45,
      clipBehavior: Clip.antiAlias,
      child: ChatmeGlassEdge(
        borderRadius: BorderRadius.circular(_floatingHeaderHeight / 2),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: _floatingHeaderHeight,
            height: _floatingHeaderHeight,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderCapsule({
    Key? key,
    required Color color,
    required Widget child,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
    VoidCallback? onTap,
  }) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(_floatingHeaderHeight / 2),
    );
    final content = Padding(padding: padding, child: child);
    return Material(
      key: key,
      color: color,
      shape: shape,
      elevation: 1.5,
      shadowColor: Colors.black45,
      clipBehavior: Clip.antiAlias,
      child: ChatmeGlassEdge(
        borderRadius: BorderRadius.circular(_floatingHeaderHeight / 2),
        child: onTap == null
            ? SizedBox(height: _floatingHeaderHeight, child: content)
            : InkWell(
                onTap: onTap,
                customBorder: shape,
                child: SizedBox(height: _floatingHeaderHeight, child: content),
              ),
      ),
    );
  }

  Widget _buildHeaderAction({
    required Key key,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(child: child),
      ),
    );
  }

  void _openContactProfile() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ContactProfilePage(
          contact: widget.contact,
          relayManager: widget.relayManager,
        ),
      ),
    );
  }

  void _startCall({CallMediaType mediaType = CallMediaType.voice}) {
    final String pubkey = widget.contact.pubkey;
    final int colorValue =
        int.tryParse(pubkey.substring(0, 8), radix: 16) ?? 0xFF000000;
    final Color warnaKontak = Color(colorValue | 0xFF000000);
    final currentContext = context;
    final displayName =
        AppSettings.getContactDisplayName(widget.contact);

    Future.delayed(Duration.zero, () {
      if (currentContext.mounted) {
        CallManager.instance.startCallFlow(
          context: currentContext,
          peerName: displayName,
          peerPubkey: pubkey,
          relay: widget.relayManager,
          peerColor: warnaKontak,
          mediaType: mediaType,
        );
      }
    });
  }

  Widget _buildDateDivider(String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: ChatmeColors.surfaceOverlay,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(color: Colors.black.withAlpha(10), blurRadius: 1)
            ],
          ),
          child: Text(
            label,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: ChatmeColors.accentPrimary
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedAttachmentSheet(double sheetProgress) {
    return ChatMediaAttachmentPanel(
      items: _recentMediaItems,
      expectedCount: _recentMediaExpectedCount,
      scrollController: _recentMediaScrollController,
      expanded: true,
      sheetProgress: sheetProgress,
      onExpand: _expandAttachmentPanel,
      onCollapse: _collapseAttachmentPanel,
      onCamera: _openCameraFromAttachmentPanel,
      onGallery: _openGalleryFromAttachmentPanel,
      onLoadMore: _loadMoreRecentMediaIfNeeded,
      onMedia: _sendMediaFromAttachmentPanel,
    );
  }

  Widget _buildComposerDock() {
    // Built here, once per setState, so the keyboard animation only rebuilds
    // the small builder below and reuses these same widgets.
    final composer = _buildFloatingInputBar();

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        _emojiRevealController,
        _emojiPanelMounted,
        _attachmentPanelMounted,
        _attachmentSheetController,
      ]),
      builder: (context, _) {
        final emojiMounted = _emojiPanelMounted.value;
        final attachmentMounted = _attachmentPanelMounted.value;
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
        final panelHeight = _emojiPanelHeight;
        final sheetActive = attachmentMounted &&
            (_attachmentPanelExpanded || _attachmentSheetController.value > 0);

        // Both panels open at the same compact height. The reveal animation
        // only fades the emoji content; it never resizes this reserved area,
        // so switching attach <-> emoji keeps the composer exactly in place.
        final panelMounted = emojiMounted || attachmentMounted;
        final dockSpace = panelMounted
            ? math.max(_emojiPanelHeight, _attachmentPanelHeight)
            : 0.0;
        // While a panel is mounted, the keyboard must not resize the dock:
        // that is what makes the composer step up and down on panel swaps.
        final reserved = panelMounted
            ? math.max(safeBottom, dockSpace)
            : math.max(keyboard, safeBottom);

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: -_composerScrimFade,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('chat-bottom-scrim'),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withAlpha(0),
                            Colors.black.withAlpha(_chatScrimAlpha),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                composer,
              ],
            ),
            ColoredBox(
              key: const ValueKey('chat-bottom-scrim-fill'),
              color: Colors.black.withAlpha(_chatScrimAlpha),
              child: SizedBox(
              height: reserved,
              child: sheetActive
                  ? const ColoredBox(color: ChatmeColors.surfaceRaised)
                  : attachmentMounted
                      ? Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: _attachmentPanelHeight,
                              child: ChatMediaAttachmentPanel(
                                items: _recentMediaItems,
                                expectedCount: _recentMediaExpectedCount,
                                scrollController: _recentMediaScrollController,
                                bottomInset: safeBottom,
                                onExpand: _expandAttachmentPanel,
                                onCollapse: _collapseAttachmentPanel,
                                onCamera: _openCameraFromAttachmentPanel,
                                onGallery: _openGalleryFromAttachmentPanel,
                                onLoadMore: _loadMoreRecentMediaIfNeeded,
                                onMedia: _sendMediaFromAttachmentPanel,
                              ),
                            ),
                          ],
                        )
                      : !emojiMounted
                          ? null
                          : Stack(
                              clipBehavior: Clip.hardEdge,
                              children: [
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: panelHeight,
                                  child: FadeTransition(
                                    opacity: _emojiRevealController,
                                    child: _emojiPanelFor(safeBottom),
                                  ),
                                ),
                              ],
                            ),
            ),
            ),
          ],
        );
      },
    );
  }

  // One picker is kept and reused while the keyboard animates, since building
  // it is expensive.
  Widget _emojiPanelFor(double safeBottom) {
    final cached = _cachedEmojiPanel;
    if (cached != null &&
        _cachedEmojiPanelDark == true &&
        _cachedEmojiPanelSafeBottom == safeBottom) {
      return cached;
    }
    _cachedEmojiPanelDark = true;
    _cachedEmojiPanelSafeBottom = safeBottom;
    return _cachedEmojiPanel = RepaintBoundary(child: _buildEmojiPanel(safeBottom));
  }

  Widget _buildEmojiPanel(double safeBottom) {
    const accentColor = ChatmeColors.accentPrimary;
    const panelBg = ChatmeColors.surfaceRaised;
    const iconColor = ChatmeColors.textMuted;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: DecoratedBox(
        decoration: const BoxDecoration(color: panelBg),
        child: Column(
          children: [
            Expanded(
              child: emoji.EmojiPicker(
                textEditingController: _messageController,
                config: const emoji.Config(
                  height: null,
                  emojiViewConfig: emoji.EmojiViewConfig(
                    columns: 8,
                    emojiSizeMax: 28,
                    backgroundColor: panelBg,
                    verticalSpacing: 2,
                    horizontalSpacing: 2,
                    gridPadding: EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    noRecents: Text(
                      'No recent emoji',
                      style: TextStyle(fontSize: 13, color: Color(0xFF9E9E9E)),
                    ),
                  ),
                  categoryViewConfig: emoji.CategoryViewConfig(
                    initCategory: emoji.Category.SMILEYS,
                    backgroundColor: panelBg,
                    iconColor: iconColor,
                    iconColorSelected: accentColor,
                    indicatorColor: accentColor,
                    backspaceColor: accentColor,
                    dividerColor: Colors.transparent,
                  ),
                  bottomActionBarConfig: emoji.BottomActionBarConfig(
                    backgroundColor: panelBg,
                    buttonColor: Colors.transparent,
                    buttonIconColor: iconColor,
                    showSearchViewButton: false,
                    showBackspaceButton: true,
                  ),
                ),
              ),
            ),
            SizedBox(height: safeBottom),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingInputBar() {
    const accentColor = ChatmeColors.accentPrimary;
    const onAccentColor = ChatmeColors.onAccent;
    const inputBgColor = ChatmeColors.surfaceRaised;
    const inputTextColor = ChatmeColors.textPrimary;
    const inputHintColor = ChatmeColors.textSubtle;

    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            12, // Left
            kIsWeb ? 20 : 6, // Top
            12, // Right
            kIsWeb ? 20 : 6 // Bottom
        ),
        child: Container(
          constraints: BoxConstraints(
            minHeight: _composerBarHeight,
            maxHeight: (_replyingTo != null ? 230 : 180) +
                (_composerPreview != null ? 72 : 0),
          ),
          decoration: BoxDecoration(
            color: inputBgColor,
            borderRadius: BorderRadius.circular(_composerBarRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(30),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ChatmeGlassEdge(
            borderRadius: BorderRadius.circular(_composerBarRadius),
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_replyingTo != null) _buildReplyPreviewInside(),
              if (_composerPreview != null) _buildComposerLinkPreview(),
              if (_isRecording)
                _buildRecordingBar(accentColor, onAccentColor, inputTextColor),
              Offstage(
                offstage: _isRecording,
                child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    height: _composerBarHeight,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Center(
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Material(
                            type: MaterialType.transparency,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkResponse(
                              onTap: _toggleEmojiPanel,
                              containedInkWell: true,
                              highlightShape: BoxShape.circle,
                              child: Center(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 150),
                                  transitionBuilder: (child, animation) =>
                                      ScaleTransition(scale: animation, child: child),
                                  child: Icon(
                                    (_isEmojiPanelOpen && !_isEmojiPanelClosing)
                                        ? Icons.keyboard
                                        : Icons.emoji_emotions_outlined,
                                    key: ValueKey(_isEmojiPanelOpen && !_isEmojiPanelClosing),
                                    color: ChatmeColors.textSecondary,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(
                        minHeight: _composerBarHeight,
                      ),
                      alignment: Alignment.center,
                      child: TextField(
                        controller: _messageController,
                        focusNode: _focusNode,
                        onTap: () {
                          if (_isAttachmentPanelOpen) {
                            _openKeyboardFromAttachmentPanel(fromTap: true);
                            return;
                          }
                          _wantsKeyboard = true;
                          if (!_focusNode.hasFocus) {
                            _focusNode.allowKeyboardOnNextFocus();
                          }
                        },
                        textCapitalization: TextCapitalization.sentences,
                        maxLines: 5,
                        minLines: 1,
                        textAlignVertical: TextAlignVertical.center,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          color: inputTextColor,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Message',
                          hintStyle: TextStyle(
                            fontSize: 16,
                            height: 1.25,
                            color: inputHintColor,
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 10,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                  ),
                  if (!kIsWeb)
                    SizedBox(
                      height: _composerBarHeight,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        width: _hasText ? 0 : 40,
                        child: ClipRect(
                          child: OverflowBox(
                            minWidth: 0,
                            maxWidth: 40,
                            alignment: Alignment.centerRight,
                            child: IgnorePointer(
                              ignoring: _hasText,
                              child: AnimatedSlide(
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                offset: _hasText ? const Offset(1, 0) : Offset.zero,
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 150),
                                  opacity: _hasText ? 0 : 1,
                                  child: SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: Center(
                                      child: Material(
                                        type: MaterialType.transparency,
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkResponse(
                                          onTap: _isSending ? null : _toggleAttachmentPanel,
                                          containedInkWell: true,
                                          highlightShape: BoxShape.circle,
                                          child: const Center(
                                            child: Icon(
                                              Remix.attachment_line,
                                              size: 24,
                                              color: ChatmeColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    height: _composerBarHeight,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 2, right: 6),
                      child: Center(
                        child: GestureDetector(
                          onTap: _isSending ? null : ((_hasText || kIsWeb) ? _sendMessage : _startRecording),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            height: _composerSendSize,
                            width: _composerSendSize,
                            decoration: const BoxDecoration(
                              color: accentColor,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Icon(
                                  (_hasText || kIsWeb) ? Icons.send_rounded : Icons.mic_rounded,
                                  color: onAccentColor,
                                  size: 20),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Widget _buildComposerLinkPreview() {
    final data = _composerPreview!;
    const bgColor = ChatmeColors.surfaceOverlay;
    const titleColor = ChatmeColors.accentPrimary;
    const subColor = ChatmeColors.textSecondary;

    return Container(
      margin: const EdgeInsets.fromLTRB(
        _composerBarInset,
        _composerBarInset,
        _composerBarInset,
        0,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(_composerInnerRadius),
      ),
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            if (data.imageUrl != null)
              CachedNetworkImage(
                imageUrl: data.imageUrl!,
                width: 64,
                height: 64,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => const SizedBox(width: 64, height: 64),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.title ?? data.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: titleColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      data.description ?? data.host,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: subColor, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 20, color: subColor),
              onPressed: _dismissComposerPreview,
              constraints: const BoxConstraints(),
              padding: const EdgeInsets.only(right: 8),
            ),
          ],
        ),
      ),
    );
  }

  String _formatMessagePreview(String text) {
    final call = CallBubblePayload.tryParse(text);
    if (call != null) {
      String label = call.isMissed
          ? 'Missed Call'
          : (call.isIncoming ? 'Incoming Call' : 'Outgoing Call');

      if (call.durationSeconds > 0) {
        label =
            '$label (${DurationUtils.formatCallDuration(call.durationSeconds)})';
      }
      return label;
    }
    return text;
  }

  Widget _buildReplyPreviewInside() {
    const nameColor = ChatmeColors.accentPrimary;
    const bgColor = ChatmeColors.surfaceOverlay;
    const previewTextColor = ChatmeColors.textSecondary;
    const iconThemeColor = ChatmeColors.accentPrimary;

    return Container(
      margin: const EdgeInsets.fromLTRB(
        _composerBarInset,
        _composerBarInset,
        _composerBarInset,
        0,
      ),
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(_composerInnerRadius),
      ),
      child: Row(
        children: [
          const Icon(Icons.reply, color: iconThemeColor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    _getReplyName(_replyingTo!.senderPubkey),
                    style: const TextStyle(
                        color: nameColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 12
                    )
                ),
                Text(
                    _formatMessagePreview(_replyingTo!.plaintext),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: previewTextColor,
                        fontSize: 12
                    )
                ),
              ],
            ),
          ),
          IconButton(
              icon: const Icon(
                  Icons.close,
                  size: 20,
                  color: iconThemeColor
              ),
              onPressed: () => setState(() => _replyingTo = null),
              constraints: const BoxConstraints(),
              padding: EdgeInsets.zero
          ),
        ],
      ),
    );
  }

  Widget _wrapMyDismissible(ChatMessage message) =>
      _wrapDismissible(message, Alignment.centerRight);

  Widget _wrapTheirDismissible(ChatMessage message) =>
      _wrapDismissible(message, Alignment.centerLeft);

  Widget _wrapDismissible(ChatMessage message, Alignment alignment) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onHorizontalDragUpdate: (d) => _onSwipeUpdate(message, d),
      onHorizontalDragEnd: (_) => _onSwipeEnd(message),
      onHorizontalDragCancel: _resetSwipe,
      child: ValueListenableBuilder<double>(
        valueListenable: _dragOffsetNotifier,
        child: Align(
          alignment: alignment,
          child: _buildMessageBubble(message),
        ),
        builder: (context, offset, bubble) {
          final isDragging = _draggingId == message.id;
          final dx = isDragging ? offset : 0.0;

          return Transform.translate(
            offset: Offset(dx, 0),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                bubble!,
                if (isDragging)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: -32,
                    child: Opacity(
                      opacity: ((-dx) / 40).clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: ((-dx) / 50).clamp(0.0, 1.0),
                        child: Container(
                          width: 26,
                          height: 26,
                          margin: const EdgeInsets.only(bottom: 2),
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark ? Colors.white10 : Colors.black12,
                              width: 0.5,
                            ),
                          ),
                          child: Icon(
                            Icons.reply_rounded,
                            color: isDark ? Colors.white70 : Colors.black87,
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _onSwipeUpdate(ChatMessage message, DragUpdateDetails details) {
    if (_draggingId != null && _draggingId != message.id) return;

    final current = _dragOffsetNotifier.value;
    if (details.delta.dx >= 0 && current >= 0) return;

    _draggingId = message.id;
    final resistance = current < -30 ? 0.3 : 0.6;
    _dragOffsetNotifier.value =
        (current + details.delta.dx * resistance).clamp(-70.0, 0.0).toDouble();
  }

  void _onSwipeEnd(ChatMessage message) {
    final shouldReply =
        _draggingId == message.id && _dragOffsetNotifier.value <= -45;
    _resetSwipe();

    if (!shouldReply || !canReplyTo(message)) return;

    HapticFeedback.mediumImpact();
    setState(() => _replyingTo = message);
    _focusComposer();
  }

  void _resetSwipe() {
    _draggingId = null;
    _dragOffsetNotifier.value = 0.0;
  }

  Widget _buildMessageBubble(ChatMessage message) {
    if (message.plaintext.startsWith('[CALL]:')) {
      return _buildCallMessageBubble(message);
    }

    final isMe = message.senderPubkey == AppSettings.instance.myPubkey;
    final bubbleColor = isMe ? ChatmeColors.bubbleOutgoing : ChatmeColors.bubbleIncoming;
    const textColor = ChatmeColors.textPrimary;

    final previewUrl = AppSettings.instance.linkPreviewsEnabled
        ? LinkPreviewService.extractFirstUrl(message.plaintext)
        : null;
    final hasReply = message.replyToContent != null;

    return MessageBubble(
      message: message,
      isMe: isMe,
      bubbleColor: bubbleColor,
      textColor: textColor,
      footer: _buildBubbleFooter(message, textColor),
      imageFooter: _buildBubbleFooter(message, ChatmeColors.textPrimary, dim: false),
      previewUrl: previewUrl,
      replySenderName: hasReply
          ? _getReplyName(_resolveReplySenderPubkey(message))
          : null,
      replyPreview: hasReply
          ? _formatMessagePreview(message.replyToContent!)
          : null,
      onReplyTap: () => _scrollToMessage(message.replyToId),
      onLongPressStart: (details) =>
          _showReactionPopup(context, details.globalPosition, message),
    );
  }

  Widget _buildBubbleFooter(
    ChatMessage message,
    Color color, {
    bool dim = true,
  }) {
    final isMe = message.senderPubkey == AppSettings.instance.myPubkey;
    final is24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final timeStr = DateFormat(is24Hour ? 'HH:mm' : 'h:mm a').format(
      DateTime.fromMillisecondsSinceEpoch(message.timestamp),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          timeStr,
          style: TextStyle(
            color: dim ? color.withAlpha(153) : color,
            fontSize: 11,
          ),
        ),
        if (isMe) ...[
          const SizedBox(width: 4),
          _buildStatusIcon(message.status, color),
        ],
      ],
    );
  }

  Widget _buildStatusIcon(String status, Color color) {
    switch (status) {
      case 'pending':
      case 'sending':
        return Icon(Icons.access_time_rounded, size: 13, color: color.withAlpha(120));
      case 'sent':
        return Icon(Icons.done, size: 13, color: color.withAlpha(153));
      case 'read':
        return ValueListenableBuilder(
          valueListenable: Hive.box('settings').listenable(keys: ['read_receipts_enabled']),
          builder: (context, _, __) {
            if (!AppSettings.instance.readReceiptsEnabled) {
              return Icon(Icons.done, size: 13, color: color.withAlpha(153));
            }
            return const Icon(
              Icons.done_all,
              size: 13,
              color: ChatmeColors.readReceipt,
            );
          },
        );
      case 'error':
        return const Icon(Icons.error_outline, size: 13, color: ChatmeColors.statusDanger);
      default:
        return Icon(Icons.done, size: 13, color: color.withAlpha(153));
    }
  }

  Widget _buildEmptyState() {
    return Center(
        child: Opacity(
            opacity: 0.5,
            child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Remix.chat_3_line, size: 48),
                  const SizedBox(height: 16),
                  Text('No messages yet with ${widget.contact.name}')
                ]
            )
        )
    );
  }

  Widget _buildCallMessageBubble(ChatMessage message) {
    final isMe = message.senderPubkey == AppSettings.instance.myPubkey;
    final call = CallBubblePayload.tryParse(message.plaintext) ??
        const CallBubblePayload(
          direction: 'outgoing',
          mediaType: CallMediaType.voice,
          durationSeconds: 0,
        );

    final bool isMissed = call.isMissed;
    final IconData callIcon = callIconFor(
      direction: call.direction,
      mediaType: call.mediaType,
    );
    final String label = isMissed
        ? 'Missed Call'
        : (call.isIncoming ? 'Incoming Call' : 'Outgoing Call');

    final durationLabel =
        DurationUtils.formatCallDuration(call.durationSeconds);

    const normalTextColor = ChatmeColors.textPrimary;
    final textColor = isMissed ? ChatmeColors.statusDanger : normalTextColor;
    final iconColor = isMissed ? ChatmeColors.statusDanger : textColor;
    final timeColor = normalTextColor.withAlpha(153);

    final is24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final timeStr = DateFormat(is24Hour ? 'HH:mm' : 'h:mm a')
        .format(DateTime.fromMillisecondsSinceEpoch(message.timestamp));

    final bubbleColor = isMe ? ChatmeColors.bubbleOutgoing : ChatmeColors.bubbleIncoming;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          left: isMe ? 60 : 12,
          right: isMe ? 12 : 60,
          bottom: 2,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
          border: !isMe ? Border.all(color: ChatmeColors.borderSubtle, width: 0.5) : null,
        ),
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(callIcon, color: iconColor, size: 20),
                  const SizedBox(width: 10),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                      color: textColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 30),
                    child: Text(
                      durationLabel,
                      style: TextStyle(fontSize: 13, color: timeColor),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    timeStr,
                    style: TextStyle(fontSize: 11, color: timeColor),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
