// main.dart

import 'dart:io';
import 'dart:ui';
import 'dart:isolate';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:remixicon/remixicon.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'services/link_preview_service.dart';
import 'widgets/user_avatar.dart';
import 'widgets/root_back_guard.dart';
import 'widgets/chatme_nav_capsule.dart';
import 'widgets/count_badge_icon.dart';
import 'services/missed_calls_seen.dart';
import 'models/contact.dart';
import 'models/chat_message.dart';
import 'models/call_log.dart';
import 'services/app_settings.dart';
import 'services/profile_meta_store.dart';
import 'story/story_manager.dart';
import 'notification_handler.dart';
import 'services/network_manager.dart';
import 'core/theme/chatme_buttons.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/debug_logger.dart';
import 'core/utils/bg_inbox.dart';
import 'core/utils/sync_gate.dart';
import 'core/crypto/nip17.dart';
import 'core/crypto/nip17_file.dart';
import 'core/utils/main_isolate_ping.dart';
import 'core/utils/shortcut_launch.dart';
import 'room_chat.dart';
import 'relay_manager.dart';
import 'chat_manager.dart';
import 'tab_contact.dart';
import 'tab_profile.dart';
import 'tab_chat.dart';
import 'tab_calls.dart';
import 'call.dart';
import 'call_manager.dart';
import 'calls/call_media_type.dart';
import 'calls/call_pip.dart';
import 'calls/call_pip_host.dart';
import 'call_notification_handler.dart';
import 'ui/auth/create_account_page.dart';
import 'ui/auth/permission_setup.dart';
import 'ui/auth/restore_identity_page.dart';
import 'ui/auth/welcome_page.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Bumped when an identity is created, restored or removed. The root widget
/// rebuilds route '/' so the Welcome gate always reflects the current account.
final ValueNotifier<int> authRevision = ValueNotifier<int>(0);

/// Unread rule for the FCM handoff drain.
///
/// Kept in one place (and tested) because it is easy to get wrong: a message
/// marked read from a background notification is saved a moment later with
/// [wasNew] still true. Without [alreadyRead] that would re-arm the badge.
/// [isHistory] only covers restored backlog; a live message that arrives while
/// the sync gate is still active must keep its badge.
bool shouldMuteHandoffUnread({
  required bool isFromMe,
  required bool currentlyOpen,
  required bool isHistory,
  required bool wasNew,
  required bool alreadyRead,
}) =>
    isFromMe || currentlyOpen || isHistory || !wasNew || alreadyRead;

/// True when the relay already saved the missed-call bubble this note describes.
///
/// New notes carry the shared `cancel_<rumorId>` id, so the match is exact.
/// Only notes left by an older build fall back to their timestamp.
bool shouldSkipMissedCallNote({
  required String peerPubkey,
  required String eventId,
  required int timestampMs,
  required Iterable<ChatMessage> messages,
}) {
  return messages.any((msg) {
    if (msg.senderPubkey != peerPubkey) return false;
    if (!msg.plaintext.startsWith('[CALL]:missed:')) return false;
    if (eventId.isNotEmpty) return msg.id == eventId;
    return (msg.timestamp - timestampMs).abs() < 60000;
  });
}

/// Where a notification tap should navigate while the app is alive.
enum NotificationTapTarget { ignore, chat, activeCall, incomingCall }

/// Maps a notification response to the screen it should open.
///
/// Kept pure so the rule can be tested without a widget tree. Action buttons
/// (Answer, Decline, End, Reply, Mark read) carry an [actionId] and are handled
/// by their own branches, so they are not navigation taps.
NotificationTapTarget notificationTapTarget({
  required int? notificationId,
  required String? actionId,
  required String? payload,
  required bool hasActiveCall,
}) {
  if (actionId != null) return NotificationTapTarget.ignore;
  if (payload == null || payload.isEmpty) return NotificationTapTarget.ignore;
  if (notificationId == CallNotificationHandler.incomingCallNotificationId) {
    return NotificationTapTarget.incomingCall;
  }
  if (notificationId == CallNotificationHandler.activeCallNotificationId &&
      hasActiveCall) {
    return NotificationTapTarget.activeCall;
  }
  return NotificationTapTarget.chat;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    if (kIsWeb) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: "AIzaSyCQyZZuU7sKqdKNqUDWBhGwuujVxrL6T6I",
          authDomain: "chatme-412d1.firebaseapp.com",
          databaseURL: "https://chatme-412d1-default-rtdb.asia-southeast1.firebasedatabase.app",
          projectId: "chatme-412d1",
          storageBucket: "chatme-412d1.firebasestorage.app",
          messagingSenderId: "446305355740",
          appId: "1:446305355740:web:49ea3ae055fce21ca07119",
        ),
      );
    } else {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    await Hive.initFlutter();
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ContactAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(ChatMessageAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CallLogAdapter());

    await Hive.openBox('settings');
    await Hive.openBox<Contact>('contacts');
    ProfileMetaStore.watchContactDeletions(Hive.box<Contact>('contacts'));
    await Hive.openBox('chats');
    await Hive.openBox<String>('drafts');
    await Hive.openBox<int>('chat_mutes');
    await Hive.openBox<int>('chat_pins');
    await Hive.openBox<ChatMessage>('chat_msgs');
    await Hive.openBox<String>('profile_pictures');
    await Hive.openBox('profile_meta');
    await Hive.openBox<CallLog>('call_logs');
    await Hive.openBox('processed_events');
    await Hive.openBox<Map>('stories');
    await LinkPreviewService.instance.init();

    await AppSettings.instance.load();

    // Storage v2 migration: move legacy per-chat message lists into the
    // one-key-per-message layout BEFORE anything connects to the relays,
    // so there is no race with incoming events. Idempotent — an
    // interrupted run resumes on the next start.
    await ChatManager.instance.migrateLegacyChats();
    StoryManager.instance.startExpirySweep();

    // CRITICAL: Set both launch flags BEFORE runApp() to avoid race condition with build()
    CallManager.instance.launchCallerPubkey = await NotificationHandler.peekCallLaunchPubkey();
    CallManager.instance.launchAutoAccept = await NotificationHandler.peekCallLaunchAutoAccept();
    final launchPeer = CallManager.instance.launchCallerPubkey;
    CallManager.instance.launchMediaType = (launchPeer != null && launchPeer.isNotEmpty
            ? await BgInbox.peekIncomingCallMedia(launchPeer)
            : null) ??
        CallMediaType.voice;

    await NotificationHandler.stopOngoingCall();

    if (!kIsWeb) {
      final myPubkey = AppSettings.instance.myPubkey;
      if (myPubkey.isNotEmpty) {
        final connectivityResult = await Connectivity().checkConnectivity();
        final isOnline = connectivityResult.any((r) =>
        r == ConnectivityResult.mobile ||
            r == ConnectivityResult.wifi ||
            r == ConnectivityResult.ethernet
        );
        if (isOnline) {
          FirebaseMessaging.instance
              .subscribeToTopic(myPubkey)
              .timeout(const Duration(seconds: 8))
              .catchError((_) {});
        }
      }
    }

    // Notification and battery windows are opened by PermissionSetup, after
    // the UI is up and each window has an explanation that matches it.
    runApp(const ChatMeApp());

  } catch (e) {
    runApp(MaterialApp(
      home: Scaffold(body: Center(child: Text("Error Initialization: $e"))),
    ));
  }
}

class ChatMeApp extends StatefulWidget {
  const ChatMeApp({super.key});
  @override
  State<ChatMeApp> createState() => _ChatMeAppState();
}

class _ChatMeAppState extends State<ChatMeApp> with WidgetsBindingObserver {
  final RelayManager _relayManager = RelayManager();
  final NetworkManager _networkManager = NetworkManager();
  ReceivePort? _notificationPort;
  bool _drainingPendingMessages = false;

  @override
  void initState() {
    super.initState();
    authRevision.addListener(_onAuthChanged);

    // Notification bar
    if (!kIsWeb) {
      IsolateNameServer.removePortNameMapping('chatme_notification_port');
      _notificationPort = ReceivePort();
      IsolateNameServer.registerPortWithName(_notificationPort!.sendPort, 'chatme_notification_port');
      const MethodChannel('com.chatme.app/task').setMethodCallHandler((call) async {
        if (call.method == 'openActiveCall') {
          _openActiveCallScreen(fromPipExpand: call.arguments == true);
        } else if (call.method == 'pipModeChanged') {
          CallPipBridge.onNativePipModeChanged(call.arguments == true);
        }
      });
      _notificationPort!.listen((dynamic data) async {
        if (data is Map) {
          if (answerPing(data)) return;

          debugPrint('[Nav] port tap id=${data['id']} action=${data['actionId']} state=${CallManager.instance.callState}');
          final actionId = data['actionId'];
          final input = data['input'];
          final payload = data['payload'];

          if (actionId == null && payload != null) {
            switch (notificationTapTarget(
              notificationId: data['id'] is int ? data['id'] as int : null,
              actionId: actionId is String ? actionId : null,
              payload: payload is String ? payload : null,
              hasActiveCall:
                  CallManager.instance.callState != CallState.idle,
            )) {
              case NotificationTapTarget.incomingCall:
                _openIncomingCallScreen();
              case NotificationTapTarget.activeCall:
                _openActiveCallScreen();
              case NotificationTapTarget.chat:
                _navigateToChat(payload);
              case NotificationTapTarget.ignore:
                break;
            }
          } else if (actionId == 'REPLY_ACTION' && input != null && payload != null) {
            _relayManager.connectIfNeeded();
            await Future.delayed(const Duration(milliseconds: 800));
            await ChatManager.sendReplyFromNotification(
              receiverPubkey: payload,
              plaintext: input,
              relayManager: _relayManager,
            );
          } else if (actionId == CallNotificationHandler.answerActionId) {
            _answerPendingCall(callerPubkey: payload?.toString());
          } else if (actionId == CallNotificationHandler.declineActionId) {
            await _declinePendingCall(callerPubkey: payload?.toString());
          } else if (actionId == CallNotificationHandler.endCallActionId) {
            await _endActiveCallFromNotification();
          } else if (actionId == 'MARK_READ_ACTION') {
            if (payload == null || payload.isEmpty) {
              return;
            }

            try {
              _relayManager.connectIfNeeded();
              await Future.delayed(const Duration(milliseconds: 800));
              await NotificationHandler.clearNotification(payload);
              await ChatManager.instance.clearUnreadCount(payload);

              // Same policy as opening the chat: mark the whole history
              // read locally, but only acknowledge the newest few, so a
              // restored backlog cannot flood the relays or the UI isolate.
              final toAck = await ChatManager.instance
                  .markIncomingAsRead(peerPubkey: payload);
              for (final id in toAck) {
                await _relayManager.sendReceipt(id, payload, 'read');
              }
              _relayManager.onMessageReceived?.call();
            } catch (e) {
              DebugLogger.log('[Notification] MARK_READ_ACTION failed | $e', type: 'ERROR');
            }
          }
        }
      });
    }

    // All notification taps are treated as chat navigations. Register before
    // init so a cold-start launch detail or initial FCM message cannot be
    // added to the broadcast stream before anyone is listening.
    NotificationHandler.onNotificationClick.stream.listen((String? payload) {
      if (payload != null && payload.isNotEmpty) {
        _navigateToChat(payload);
      }
    });

    NotificationHandler.init(relayManager: _relayManager);

    // Move heavy operations to Post-Frame to prevent UI jank/black screen on Cold Start
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A fresh start has no live call, so drop a mark a crash left behind.
      unawaited(BgInbox.setCallActive(null));
      _drainPendingMessages();
      _applyPendingReads();
      // Re-check after relays deliver initial batch
      Future.delayed(const Duration(seconds: 6), _applyPendingReads);
      Future.delayed(const Duration(seconds: 6), _drainPendingMessages);
      _applyPendingDeclines();

      try {
        await ChatManager.instance.cleanupTempMessages();
      } catch (e) {
        DebugLogger.log('[Startup] Deferred init failed | $e', type: 'ERROR');
      }

      // Connect relay immediately (no delay) for VoIP responsiveness
      _relayManager.connect();
      _networkManager.addChangeListener(_relayManager.onNetworkChanged);
      _networkManager.onReconnect = () {
        _relayManager.connectIfNeeded();
        if (!kIsWeb) {
          final myPubkey = AppSettings.instance.myPubkey;
          if (myPubkey.isNotEmpty) {
            FirebaseMessaging.instance
                .subscribeToTopic(myPubkey)
                .catchError((_) {});
          }
        }
      };
      _networkManager.initialize();

      // Existing accounts need the same explanation as a fresh sign-in, but
      // only once the UI is visible. Signed-out devices see none of it.
      Future.delayed(
        const Duration(milliseconds: 900),
        _maybeShowPermissionSetup,
      );
    });

    _relayManager.precacheAllProfilePictures();
    WidgetsBinding.instance.addObserver(this);

    // The app may have been started by tapping a launcher shortcut.
    _openShortcutChat();

    Future.delayed(const Duration(seconds: 4), () {
      AppSettings.hydrateMissingContactNames();
    });
  }

  void _onAuthChanged() {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    navigator.pushNamedAndRemoveUntil('/', (route) => false);
    Future.delayed(
      const Duration(milliseconds: 500),
      _maybeShowPermissionSetup,
    );
  }

  void _maybeShowPermissionSetup() {
    if (!mounted || !AppSettings.instance.hasIdentity) return;
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    PermissionSetup.maybeShow(context);
  }

  /// Shared finish line for create-account and restore.
  ///
  /// The gate opens before any relay traffic; FCM follows the new key; then
  /// the root route rebuilds into MainScreen and the relay connects.
  void _completeSignIn(String reason) {
    SyncGate.start(reason);
    if (!kIsWeb) {
      final pubkey = AppSettings.instance.myPubkey;
      if (pubkey.isNotEmpty) {
        FirebaseMessaging.instance
            .subscribeToTopic(pubkey)
            .timeout(const Duration(seconds: 8))
            .catchError((_) {});
      }
    }
    _relayManager.connect();
    authRevision.value++;
  }

  void _openCreateAccount() {
    navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => CreateAccountPage(
          onAuthenticated: () => _completeSignIn('new account'),
        ),
      ),
    );
  }

  void _openRestoreAccount() {
    navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => RestoreIdentityPage(
          onAuthenticated: () => _completeSignIn('account restore'),
        ),
      ),
    );
  }

  void _answerPendingCall({String? callerPubkey}) {
    final screenAccept = CallManager.instance.incomingScreenAccept;
    if (screenAccept != null) {
      screenAccept();
      return;
    }

    final pending = CallManager.instance.pendingIncoming;
    if (pending == null) {
      // Cold start: the offer has not arrived yet. Remember the tap.
      if (callerPubkey != null && callerPubkey.isNotEmpty) {
        CallManager.instance.autoAnswerPubkey = callerPubkey;
        CallManager.instance.autoAnswerAtMs = DateTime.now().millisecondsSinceEpoch;
        _relayManager.connectIfNeeded();
      }
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) {
        // Navigator not ready yet (cold start): retry shortly.
        Future.delayed(const Duration(milliseconds: 500), _answerPendingCall);
        return;
      }

      CallManager.instance.pendingIncoming = null;
      CallScreenNavigator.showCallScreen(
        context: ctx,
        peerName: pending.callerName,
        peerPubkey: pending.callerPubkey,
        isIncoming: true,
        relay: _relayManager,
        peerColor: pending.callerColor,
        remoteSdp: pending.remoteSdp,
        autoAccept: true,
        mediaType: pending.mediaType,
      );
    });
  }

  /// Shows the ringing call screen when the user taps the call notification,
  /// or when Android launches it from the notification's full-screen intent.
  ///
  /// The plugin reuses the notification tap intent for the full-screen launch,
  /// so without this branch that launch fell through to [_navigateToChat] and
  /// opened the caller's room instead of the call.
  void _openIncomingCallScreen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = CallManager.instance.pendingIncoming;
      if (pending == null) {
        // A tap on a stale ringing notification must not arm anything while
        // another call is already live.
        if (CallManager.instance.callState != CallState.idle) return;
        // Backgrounded app: the relay may not have delivered the offer yet.
        // Let the relay open the screen as soon as it arrives, through the
        // same pending-call contract used by a notification launch.
        CallManager.instance.openCallScreenOnOffer = true;
        CallManager.instance.openCallScreenAtMs =
            DateTime.now().millisecondsSinceEpoch;
        _relayManager.connectIfNeeded();
        return;
      }

      final ctx = navigatorKey.currentContext;
      if (ctx == null) {
        // Navigator not ready yet (cold start): retry shortly.
        Future.delayed(
          const Duration(milliseconds: 500),
          _openIncomingCallScreen,
        );
        return;
      }
      if (CallScreenNavigator.openScreensNotifier.value > 0) return;

      CallScreenNavigator.showCallScreen(
        context: ctx,
        peerName: pending.callerName,
        peerPubkey: pending.callerPubkey,
        isIncoming: true,
        relay: _relayManager,
        peerColor: pending.callerColor,
        remoteSdp: pending.remoteSdp,
        autoAccept: false,
        // A notification can be opened over the lockscreen. Close the app when
        // the call ends so the main screen is not left sitting on top of it.
        closeAppWhenCallEnds: true,
        mediaType: pending.mediaType,
      );
    });
  }

  Future<void> _declinePendingCall({String? callerPubkey}) async {
    final pending = CallManager.instance.pendingIncoming;
    final target = pending?.callerPubkey ?? callerPubkey;
    final callerName = pending?.callerName ??
        (callerPubkey != null && callerPubkey.isNotEmpty
            ? (Hive.box<Contact>('contacts').get(callerPubkey)?.displayName ??
            AppSettings.formatDisplayName(callerPubkey))
            : 'Kontak');
    if (target == null || target.isEmpty) return;

    final screenDecline = CallManager.instance.incomingScreenDecline;
    if (screenDecline != null) {
      try {
        await Hive.box('settings').put(
          'declined_call_$target',
          DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {}
      CallManager.instance.pendingIncoming = null;
      screenDecline();
      return;
    }

    try {
      if (!Hive.isBoxOpen('settings')) {
        await Hive.openBox('settings');
      }
      await Hive.box('settings').put(
        'declined_call_$target',
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}

    CallManager.instance.pendingIncoming = null;
    CallManager.instance.autoAnswerPubkey = null;

    if (pending == null) {
      // Cold start: relays may not be connected yet, give them a moment.
      _relayManager.connectIfNeeded();
      await Future.delayed(const Duration(milliseconds: 1500));
    }

    await _relayManager.sendCallSignal(target, {'type': 'hangup'});

    // Save the room bubble first so the calls tab can never show an entry
    // without a matching bubble.
    final mediaType = pending?.mediaType ?? CallMediaType.voice;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final bubbleKey = await ChatManager.instance.saveCallBubble(
      myPubkey: AppSettings.instance.myPubkey,
      peerPubkey: target,
      direction: 'incoming',
      durationSeconds: 0,
      timestampMs: nowMs,
      mediaType: mediaType,
    );

    if (bubbleKey == null) {
      debugPrint('[Call] Skip call log on decline: room bubble was not saved');
    } else {
      try {
        if (!Hive.isBoxOpen('call_logs')) {
          await Hive.openBox<CallLog>('call_logs');
        }
        Hive.box<CallLog>('call_logs').add(CallLog(
          id: nowMs.toString(),
          peerPubkey: target,
          peerName: callerName,
          direction: 'incoming',
          mediaType: mediaType.wireValue,
          timestamp: nowMs,
          durationSeconds: 0,
        ));
      } catch (e) {
        debugPrint('[Call] Error saving CallLog on decline: $e');
      }
    }
    CallManager.instance.clearIdleSession();
  }

  /// Applies "mark as read" taps done while the app was closed.
  Future<void> _applyPendingReads() async {
    if (kIsWeb) return;
    try {
      // Ids recorded while the app was closed are obsolete now.
      await BgInbox.clearAllUnread();

      final reads = await BgInbox.peekReads();
      for (final entry in reads.entries) {
        final peer = entry.key;
        final readIds = entry.value.toSet();
        final myPubkey = AppSettings.instance.myPubkey;
        final chatKey = ChatManager.instance.getChatKey(myPubkey, peer);

        final messages = await ChatManager.instance.getMessages(peer);
        bool stillUnread = false;
        for (final m in messages) {
          if (m.senderPubkey != peer) continue;
          if (readIds.contains(m.id)) {
            if (m.status != 'read') {
              await ChatManager.instance.updateMessageStatus(
                m.id, 'read', chatKey: chatKey,
              );
            }
            await BgInbox.consumeRead(peer, m.id);
          } else if (m.status != 'read') {
            stillUnread = true;
          }
        }
        if (!stillUnread) await ChatManager.instance.clearUnreadCount(peer);
      }
    } catch (e) {
      DebugLogger.log('[Notification] Apply pending reads failed | $e', type: 'ERROR');
    }
  }

  /// Persists gift wraps handed off by the FCM isolate when the app was closed.
  ///
  /// The background isolate only writes ciphertext. Verification happens here,
  /// in the main isolate, before anything reaches Hive. A file stays on disk
  /// when verification or saving fails and is retried until the TTL expires.
  Future<void> _drainPendingMessages() async {
    if (kIsWeb || _drainingPendingMessages) return;
    final myPubkey = AppSettings.instance.myPubkey;
    final myPrivkey = AppSettings.instance.myPrivkey;
    if (myPubkey.isEmpty || myPrivkey.isEmpty) return;

    _drainingPendingMessages = true;
    try {
      const ttlMs = 7 * 24 * 60 * 60 * 1000;
      final now = DateTime.now().millisecondsSinceEpoch;
      final items = await BgInbox.peekPendingMessages();
      final contactsBox = Hive.box<Contact>('contacts');

      for (final item in items) {
        if (now - item.writtenAtMs > ttlMs) {
          await BgInbox.consumePendingMessage(item.file);
          continue;
        }

        try {
          final result = await Nip17.unwrap(
            giftWrapEvent: {
              'pubkey': item.ephemeralPubkey,
              'content': item.ciphertext,
              'kind': 1059,
            },
            receiverPrivkey: myPrivkey,
            receiverPubkey: myPubkey,
          );

          if (result.rumorKind != Nip17.kindRumor &&
              result.rumorKind != Nip17.kindFile) {
            await BgInbox.consumePendingMessage(item.file);
            continue;
          }

          Map<String, String> fileMap = const {};
          String plaintext = result.plaintext;
          if (result.rumorKind == Nip17.kindFile) {
            final fileMessage = FileMessage.parse(
              content: result.plaintext,
              tags: result.rumorTags,
            );
            if (fileMessage == null) {
              await BgInbox.consumePendingMessage(item.file);
              continue;
            }
            fileMap = fileMessage.toMap();
            plaintext = fileMessage.previewLabel;
          }

          final peer = result.senderPubkey;
          final bool isFromMe = peer == myPubkey;
          final chatKey = ChatManager.instance.getChatKey(myPubkey, peer);
          final replyToId = result.replyToId;
          String? replyToContent;
          String? replyToSenderPubkey;
          if (replyToId != null) {
            final original = await ChatManager.instance
                .getMessageById(replyToId, chatKey);
            replyToContent = original?.plaintext;
            replyToSenderPubkey = original?.senderPubkey;
          }

          final message = ChatMessage(
            id: result.rumorId,
            senderPubkey: peer,
            receiverPubkey: myPubkey,
            content: result.plaintext,
            plaintext: plaintext,
            timestamp: result.timestamp,
            status: SyncGate.initialStatusFor(
              isFromMe: isFromMe,
              timestamp: result.timestamp,
            ),
            chatKey: chatKey,
            replyToId: replyToId,
            replyToContent: replyToContent,
            replyToSenderPubkey: replyToSenderPubkey,
            giftWrapId: item.eventId,
            file: fileMap,
          );
          final wasNew = await ChatManager.instance.saveMessage(
            message,
            touchChatList: false,
            updateContactPreview: false,
            notify: false,
          );

          // saveMessage swallows its own errors. Only drop the spool file once
          // the message is really in Hive; otherwise keep it for the next
          // drain (it stays valid until the TTL expires).
          if (!await ChatManager.instance.isMessageExists(
            result.rumorId,
            chatKey,
          )) {
            DebugLogger.log(
              '[FcmHandoff] save did not persist ${result.rumorId}, will retry',
              type: 'ERROR',
            );
            continue;
          }

          // Same rule as the relay drain (relay_manager.dart): a message that
          // was marked read while still in the spool must not raise the badge
          // just because this is the first time we save it in Hive.
          final saved = ChatManager.instance.getMessageByIdSync(
            result.rumorId,
            chatKey,
          );
          final bool alreadyRead = saved?.status == 'read';

          final preview = plaintext.length > 50
              ? '${plaintext.substring(0, 50)}...'
              : plaintext;
          final bool currentlyOpen =
              _relayManager.currentlyChattingWith == peer;
          final bool muteUnread = shouldMuteHandoffUnread(
            isFromMe: isFromMe,
            currentlyOpen: currentlyOpen,
            isHistory: SyncGate.isHistory(message.timestamp),
            wasNew: wasNew,
            alreadyRead: alreadyRead,
          );

          var contact = contactsBox.get(peer);
          if (contact == null) {
            contact = Contact(
              pubkey: peer,
              name: '',
              lastChatTime: message.timestamp,
              lastMessage: preview,
              unreadCount: muteUnread ? 0 : 1,
              isSaved: false,
            );
          } else {
            if (message.timestamp >= contact.lastChatTime) {
              contact.lastChatTime = message.timestamp;
              contact.lastMessage = preview;
            }
            if (!muteUnread) contact.unreadCount++;
            if (currentlyOpen) contact.unreadCount = 0;
          }
          await contactsBox.put(peer, contact);

          await BgInbox.consumePendingMessage(item.file);
        } catch (e) {
          DebugLogger.log('[FcmHandoff] drain failed | $e', type: 'ERROR');
        }
      }
    } catch (e) {
      DebugLogger.log('[FcmHandoff] peek failed | $e', type: 'ERROR');
    } finally {
      _drainingPendingMessages = false;
    }
  }

  /// Saves records of calls declined or missed while the app was closed.
  Future<void> _applyPendingDeclines() async {
    if (kIsWeb) return;
    try {
      final myPubkey = AppSettings.instance.myPubkey;
      final declinedAt = <String, int>{};

      // 1) Calls declined from the notification.
      final declined = await BgInbox.takeDeclinedCalls();
      for (final d in declined) {
        declinedAt[d.key] = d.value;
        await _markCallHandled(d.key, d.value);
        final media = await BgInbox.peekIncomingCallMedia(
          d.key,
          nowMs: d.value,
        ) ??
            CallMediaType.voice;
        await _saveCallRecord(d.key, d.value, 'incoming', mediaType: media);
      }

      // 2) Calls that went unanswered (caller cancelled or timed out).
      final missed = await BgInbox.takeMissedCalls();
      for (final note in missed) {
        final peer = note.peerPubkey;
        final ts = note.timestampMs;

        // Mark the call as handled first: the relay will replay its old
        // offer/hangup signals, and those must not ring or log again.
        await _markCallHandled(peer, ts);

        // The user declined this call: it is not a missed call.
        final declinedTs = declinedAt[peer];
        if (declinedTs != null && (ts - declinedTs).abs() < 60000) continue;

        // The app already recorded this missed call through the relay.
        if (myPubkey.isNotEmpty) {
          final existing = await ChatManager.instance.getMessages(peer);
          if (shouldSkipMissedCallNote(
            peerPubkey: peer,
            eventId: note.eventId,
            timestampMs: ts,
            messages: existing,
          )) {
            continue;
          }
        }

        await _saveCallRecord(
          peer,
          ts,
          'missed',
          eventId: note.eventId.isEmpty ? null : note.eventId,
          mediaType: note.mediaType,
        );
      }

      // 3) Replies sent from a notification: refresh the chat list preview.
      final repliedPeers = await BgInbox.takeSentReplies();
      for (final peer in repliedPeers) {
        await _refreshChatPreview(peer);
      }
    } catch (e) {
      DebugLogger.log('[Call] Apply pending call notes failed | $e', type: 'ERROR');
    }
  }

  /// Sets the chat list preview to the newest message of the chat.
  Future<void> _refreshChatPreview(String peer) async {
    try {
      final messages = await ChatManager.instance.getMessages(peer);
      if (messages.isEmpty) return;
      final last = messages.last;
      final box = Hive.box<Contact>('contacts');
      final contact = box.get(peer);
      if (contact == null) return;
      if (last.timestamp >= contact.lastChatTime) {
        contact.lastMessage = last.plaintext;
        contact.lastChatTime = last.timestamp;
        await box.put(peer, contact);
      }
    } catch (_) {}
  }

  /// Makes the offer filter ignore signals of a call that is already over.
  Future<void> _markCallHandled(String peer, int ts) async {
    try {
      final box = Hive.box('settings');
      final old = (box.get('declined_call_$peer', defaultValue: 0) as int);
      if (ts > old) await box.put('declined_call_$peer', ts);
    } catch (_) {}
  }

  /// Saves a call record in the Calls tab and in the chat room.
  Future<void> _saveCallRecord(
    String peer,
    int ts,
    String direction, {
    String? eventId,
    CallMediaType mediaType = CallMediaType.voice,
  }) async {
    final contact = Hive.box<Contact>('contacts').get(peer);
    final name = contact?.displayName ?? AppSettings.formatDisplayName(peer);
    final recordId = (eventId != null && eventId.isNotEmpty)
        ? eventId
        : ts.toString();

    final bubbleKey = await ChatManager.instance.saveCallBubble(
      myPubkey: AppSettings.instance.myPubkey,
      peerPubkey: peer,
      direction: direction,
      durationSeconds: 0,
      timestampMs: ts,
      messageId: eventId,
      mediaType: mediaType,
      notify: false,
    );
    if (bubbleKey == null) {
      DebugLogger.log('[Call] Skip call log: room bubble was not saved',
          type: 'ERROR');
      return;
    }

    // Any notification for this call was already shown from the background.
    // Claim the push id as well, so a late FCM replay cannot alert it again.
    try {
      final settings = Hive.box('settings');
      await settings.put('notified_call_$ts', true);
      if (eventId != null && eventId.isNotEmpty) {
        await settings.put('notified_$eventId', true);
      }
    } catch (_) {}

    final logs = Hive.box<CallLog>('call_logs');
    if (!logs.containsKey(recordId)) {
      await logs.put(recordId, CallLog(
        id: recordId,
        peerPubkey: peer,
        peerName: name,
        direction: direction,
        mediaType: mediaType.wireValue,
        timestamp: ts,
        durationSeconds: 0,
      ));
    }
  }

  Future<void> _endActiveCallFromNotification() async {
    final manager = CallManager.instance;
    if (manager.callState == CallState.idle) {
      await NotificationHandler.stopOngoingCall();
      return;
    }
    final peer = manager.activePeerPubkey;
    if (peer != null && peer.isNotEmpty) {
      await _relayManager.sendCallSignal(peer, {'type': 'hangup'});
    }
    await manager.stopCall(sendHangupSignal: false, byUser: true);
  }

  void _openActiveCallScreen({bool fromPipExpand = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = navigatorKey.currentContext;
      final manager = CallManager.instance;
      if (ctx == null || manager.callState == CallState.idle) return;
      if (CallScreenNavigator.openScreensNotifier.value > 0) return;
      final route = fromPipExpand
          ? PageRouteBuilder<void>(
              // No route animation: the video is already full screen in the
              // native PiP window, so we reveal the call screen in place and let
              // CallScreen fade its controls in.
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (context, animation, secondaryAnimation) =>
                  CallScreen(
                peerName: manager.activePeerName ?? 'Unknown',
                peerPubkey: manager.activePeerPubkey ?? '',
                isIncoming: false,
                relay: _relayManager,
                peerColor: manager.activePeerColor ?? Colors.blue,
                mediaType: manager.mediaType,
                animateEntry: true,
                onClose: () {},
              ),
            )
          : MaterialPageRoute<void>(
              fullscreenDialog: true,
              builder: (context) => CallScreen(
                peerName: manager.activePeerName ?? 'Unknown',
                peerPubkey: manager.activePeerPubkey ?? '',
                isIncoming: false,
                relay: _relayManager,
                peerColor: manager.activePeerColor ?? Colors.blue,
                mediaType: manager.mediaType,
                onClose: () {},
              ),
            );
      Navigator.of(ctx).push(route);
    });
  }

  void _navigateToChat(String pubkey) {
    if (pubkey.isEmpty) return;

    // Robust cold-start navigation check: ensure navigator is ready
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigatorKey.currentState != null) {
        final contactsBox = Hive.box<Contact>('contacts');
        final contact = contactsBox.get(pubkey) ?? Contact(
          pubkey: pubkey,
          name: AppSettings.formatDisplayName(pubkey),
        );

        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (context) => ChatDetailScreen(
              contact: contact,
              relayManager: _relayManager,
            ),
          ),
        );
      } else {
        Future.delayed(const Duration(milliseconds: 500), () {
          _navigateToChat(pubkey);
        });
      }
    });
  }

  /// Opens the chat of a tapped launcher shortcut, if there is one. The Android
  /// side hands the pubkey over once, so checking on every resume is safe.
  Future<void> _openShortcutChat() async {
    final pubkey = await ShortcutLaunch.takeLaunchPubkey();
    if (pubkey != null && mounted) {
      _navigateToChat(pubkey);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // A shortcut tapped while the app was in the background is only known to
      // Android at that moment, so look for it when the app comes back.
      _openShortcutChat();
      _drainPendingMessages();
    }
  }

  @override
  void dispose() {
    authRevision.removeListener(_onAuthChanged);
    _notificationPort?.close();
    WidgetsBinding.instance.removeObserver(this);
    StoryManager.instance.dispose();
    _networkManager.removeChangeListener(_relayManager.onNetworkChanged);
    _relayManager.dispose();
    _networkManager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        systemNavigationBarColor: ChatmeColors.backgroundPrimary,
        systemNavigationBarIconBrightness: Brightness.light,
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
      child: MaterialApp(
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        theme: _buildTheme(),
        darkTheme: _buildTheme(),
        initialRoute: '/',
        builder: (context, child) => CallPipHost(
          manager: CallManager.instance,
          relayManager: _relayManager,
          inPictureInPicture: CallPipBridge.inPictureInPicture,
          openScreens: CallScreenNavigator.openScreensNotifier,
          setAutoEnter: CallPipBridge.setAutoEnter,
          exitPip: CallPipBridge.exit,
          onOpenCall: _openActiveCallScreen,
          child: child ?? const SizedBox.shrink(),
        ),
        routes: {
          '/': (context) {
            if (!AppSettings.instance.hasIdentity) {
              return WelcomePage(
                onCreateAccount: _openCreateAccount,
                onRestoreAccount: _openRestoreAccount,
              );
            }
            final callerPubkey = CallManager.instance.launchCallerPubkey;
            if (callerPubkey != null && callerPubkey.isNotEmpty) {
              final contact = Hive.box<Contact>('contacts').get(callerPubkey);
              Color peerColor = ChatmeColors.accentStrong;
              try {
                peerColor = Color(
                    int.parse(callerPubkey.substring(0, 8), radix: 16) | 0xFF000000);
              } catch (_) {}
              return CallScreen(
                peerName: contact?.displayName ??
                    AppSettings.formatDisplayName(callerPubkey),
                peerPubkey: callerPubkey,
                isIncoming: true,
                relay: _relayManager,
                peerColor: peerColor,
                onClose: () {},
                autoAccept: CallManager.instance.launchAutoAccept,
                mediaType: CallManager.instance.launchMediaType,
              );
            }
            return MainScreen(
              relayManager: _relayManager,
              networkManager: _networkManager,
            );
          },
        },
      ),
    );
  }

  ThemeData _buildTheme() {
    const scheme = ColorScheme.dark(
      primary: ChatmeColors.accentPrimary,
      onPrimary: ChatmeColors.onAccent,
      secondary: ChatmeColors.accentStrong,
      onSecondary: ChatmeColors.onAccent,
      surface: ChatmeColors.surfaceRaised,
      onSurface: ChatmeColors.textPrimary,
      error: ChatmeColors.statusDanger,
      onError: ChatmeColors.textPrimary,
    );

    return ThemeData(
      textButtonTheme: chatmeTextButtonTheme,
      switchTheme: chatmeSwitchTheme,
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: ChatmeColors.backgroundPrimary,
      colorScheme: scheme,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        backgroundColor: ChatmeColors.backgroundPrimary,
        foregroundColor: ChatmeColors.textPrimary,
        titleTextStyle: TextStyle(
          color: ChatmeColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: ChatmeColors.backgroundPrimary,
        indicatorColor: ChatmeColors.navIndicator,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        overlayColor: WidgetStatePropertyAll<Color?>(Colors.transparent),
      ),
      cardColor: ChatmeColors.surfaceRaised,
      dividerColor: ChatmeColors.dividerSubtle,
      iconTheme: const IconThemeData(color: ChatmeColors.textPrimary),
    );
  }
}

class MainScreen extends StatefulWidget {
  final RelayManager relayManager;
  final NetworkManager networkManager;

  const MainScreen({super.key, required this.relayManager, required this.networkManager});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  static const int _callsIndex = 1;

  int _selectedIndex = 0;
  int _callsSeenAt = 0;
  bool _keyboardOpen = false;
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _selectedIndex);
    if (Hive.isBoxOpen('settings')) {
      _callsSeenAt = Hive.box('settings')
          .get(MissedCallsSeen.settingsKey, defaultValue: 0) as int;
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _pageController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Missed calls count as seen when the Calls tab is opened and again when it
  /// is left, so a call that lands while it is on screen never badges later.
  /// This runs on tab changes, not when the page builds, because the PageView
  /// can build a neighbouring page before the user reaches it.
  void _selectTab(int index) {
    if (index == _selectedIndex) return;
    final touchesCalls = index == _callsIndex || _selectedIndex == _callsIndex;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      _selectedIndex = index;
      if (touchesCalls) _callsSeenAt = nowMs;
    });
    if (touchesCalls && Hive.isBoxOpen('settings')) {
      unawaited(Hive.box('settings').put(MissedCallsSeen.settingsKey, nowMs));
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = View.of(context).viewInsets.bottom > 0;
    if (open != _keyboardOpen) {
      setState(() => _keyboardOpen = open);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Android can leave a healthy socket open while it silently stops
      // delivering. Re-sending the REQs with the local `since` lets the relay
      // replay anything missed, and reconnect any socket that really dropped.
      widget.relayManager.refreshSubscriptionsAfterResume();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CallState>(
      valueListenable: CallManager.instance.callStateNotifier,
      builder: (context, callState, child) {
        return RootBackGuard(
          allowExit: callState == CallState.idle,
          onMoveToBack: () {
            unawaited(CallPipWindow.openIfLive(CallManager.instance));
            const MethodChannel('com.chatme.app/task')
                .invokeMethod('moveToBack');
          },
          child: child!,
        );
      },
      child: _buildMainScaffold(),
    );
  }

  Widget _buildMainScaffold() {
    final systemBottom = MediaQuery.viewPaddingOf(context).bottom;
    final reserve = ChatmeNavCapsule.reserveFor(systemBottom);
    return Scaffold(
      body: ChatmeNavInset(
        bottom: reserve,
        fabLift: ChatmeNavCapsule.footprint,
        child: Stack(
          children: [
            Positioned.fill(
              child: PageView(
                controller: _pageController,
                onPageChanged: _selectTab,
                children: [
                  ChatsScreen(relayManager: widget.relayManager),
                  CallsScreen(relayManager: widget.relayManager),
                  ContactsScreen(relayManager: widget.relayManager),
                  ProfileScreen(
                    relayManager: widget.relayManager,
                    onResetComplete: () {
                      setState(() => _selectedIndex = 0);
                      _pageController.jumpToPage(0);
                      // signOut() left the device signed out; rebuild route '/'.
                      authRevision.value++;
                    },
                  ),
                ],
              ),
            ),
            if (!_keyboardOpen) ...[
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: reserve,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('chatme-nav-scrim'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withAlpha(0),
                          Colors.black.withAlpha(ChatmeNavCapsule.scrimAlpha),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: systemBottom + ChatmeNavCapsule.bottomGap,
                child: _buildBottomNav(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNav() {
    return ValueListenableBuilder(
      valueListenable: Hive.box<Contact>('contacts').listenable(),
      builder: (context, Box<Contact> box, _) {
        final totalUnread = box.values.where((contact) => contact.unreadCount > 0).length;
        return ValueListenableBuilder<Box<CallLog>>(
          valueListenable: Hive.box<CallLog>('call_logs').listenable(),
          builder: (context, callBox, _) {
            final missedCalls = _selectedIndex == _callsIndex
                ? 0
                : MissedCallsSeen.unseenCount(callBox.values, _callsSeenAt);
            return _buildCapsule(totalUnread, missedCalls);
          },
        );
      },
    );
  }

  Widget _buildCapsule(int totalUnread, int missedCalls) {
    return ChatmeNavCapsule(
      selectedIndex: _selectedIndex,
      onSelected: (index) {
        if (index == _selectedIndex) return;
        _selectTab(index);
        _pageController.jumpToPage(index);
      },
      items: [
        ChatmeNavCapsuleItem(
          label: 'Chats',
          icon: Badge(
              label: Text(
                '$totalUnread',
                style: const TextStyle(color: ChatmeColors.badgeOnDanger),
              ),
              backgroundColor: ChatmeColors.badgeDanger,
              isLabelVisible: totalUnread > 0,
              child: const Icon(
                Remix.chat_3_line,
                size: ChatmeNavCapsule.iconSize,
                color: Colors.white,
              )),
          selectedIcon: Badge(
              label: Text(
                '$totalUnread',
                style: const TextStyle(color: ChatmeColors.badgeOnDanger),
              ),
              backgroundColor: ChatmeColors.badgeDanger,
              isLabelVisible: totalUnread > 0,
              child: const Icon(
                Remix.chat_3_fill,
                size: ChatmeNavCapsule.iconSize,
                color: Colors.white,
              )),
        ),
        ChatmeNavCapsuleItem(
          label: 'Calls',
          icon: CountBadgeIcon(icon: Icons.phone_outlined, count: missedCalls),
          selectedIcon:
              CountBadgeIcon(icon: Icons.phone, count: missedCalls),
        ),
        const ChatmeNavCapsuleItem(
          label: 'Contacts',
          icon: Icon(
            Remix.contacts_line,
            size: ChatmeNavCapsule.iconSize,
            color: Colors.white,
          ),
          selectedIcon: Icon(
            Remix.contacts_fill,
            size: ChatmeNavCapsule.iconSize,
            color: Colors.white,
          ),
        ),
        ChatmeNavCapsuleItem(
          label: 'Me',
          icon: _buildMeIcon(),
          selectedIcon: _buildMeIcon(),
        ),
      ],
    );
  }

  Widget _buildMeIcon() {
    // Only identity and photo changes affect this icon. Listening to the
    // whole settings box rebuilt it on every unrelated write.
    return ValueListenableBuilder(
      valueListenable: Hive.box('settings').listenable(
        keys: const ['my_pubkey', 'my_nip05', 'my_photo_path'],
      ),
      builder: (context, _, __) {
        final settings = AppSettings.instance;
        final photoPath = settings.myPhotoPath;
        final hasLocalPhoto = !kIsWeb &&
            photoPath.isNotEmpty &&
            File(photoPath).existsSync();

        if (hasLocalPhoto) {
          return CircleAvatar(
            radius: ChatmeNavCapsule.iconSize / 2,
            backgroundImage: FileImage(File(photoPath)),
          );
        }

        return UserAvatar(
          pubkey: settings.myPubkey,
          name: settings.myName.isNotEmpty ? settings.myName : null,
          radius: ChatmeNavCapsule.iconSize / 2,
          relayManager: widget.relayManager,
        );
      },
    );
  }
}