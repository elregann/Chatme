// chat_notification_handler.dart

import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'core/crypto/nip17.dart';
import 'core/crypto/nip17_file.dart';
import 'core/crypto/nip04.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/notification_entry.dart';
import 'core/utils/notification_profile.dart';
import 'core/utils/notification_summary.dart';
import 'core/utils/sync_gate.dart';
import 'core/utils/shortcut_helper.dart';
import 'call_notification_handler.dart';
import 'calls/call_media_type.dart';
import 'calls/call_notification_text.dart';
import 'core/utils/bg_inbox.dart';
import 'services/chat_mute_store.dart';
import 'services/identity_secret_store.dart';

/// Background FCM handler for chat (runs in separate isolate).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await Hive.initFlutter();

  final senderPubkey = message.data['senderPubkey'] ?? '';
  final senderName = message.data['senderName'] ?? 'New Message';
  final ciphertext = message.data['ciphertext'] ?? '';
  final ephemeralPubkey = message.data['ephemeralPubkey'] ?? '';
  final eventId = message.data['eventId'] ?? '';

  if (senderPubkey.isEmpty || eventId.isEmpty) return;

  // Incoming call: ring and show Answer / Decline, skip chat handling.
  if (message.data['type'] == 'call') {
    // A call is already running with someone else: stay silent. The caller's
    // later cancel still leaves the usual missed call.
    final busyWith = await BgInbox.activeCallPeer();
    if (busyWith != null && busyWith != senderPubkey) return;

    // Older pushes and older senders have no media field: stay voice.
    final mediaType = CallMediaType.fromWire(message.data['mediaType']);
    await BgInbox.recordIncomingCall(senderPubkey, mediaType);

    final callPlugin = FlutterLocalNotificationsPlugin();
    await callPlugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_stat_chatme'),
    ));
    await CallNotificationHandler.showIncomingCall(
      plugin: callPlugin,
      callerPubkey: senderPubkey,
      callerName: senderName,
      nameHint: ChatNotificationHandler.pushNameHint(message.data),
      avatarHint: ChatNotificationHandler.pushAvatarHint(message.data),
      mediaType: mediaType,
    );
    return;
  }

  // Caller hung up or timed out: dismiss the ringing notification.
  if (message.data['type'] == 'call_cancel') {
    final mediaType = CallMediaType.fromWire(message.data['mediaType']);
    final cancelPlugin = FlutterLocalNotificationsPlugin();
    await cancelPlugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_stat_chatme'),
    ));
    await cancelPlugin
        .cancel(CallNotificationHandler.incomingCallNotificationId);

    // Same contract as a chat push: one flag per event id. A local relay
    // teardown consumes it, so the two paths cannot show two Missed Call rows.
    final settingsBox = await Hive.openBox('settings');
    if (settingsBox.get('notified_$eventId', defaultValue: false) == true) {
      return;
    }
    await settingsBox.put('notified_$eventId', true);

    // Leave a note: the app saves the missed call the next time it opens.
    await BgInbox.recordMissedCall(
      senderPubkey,
      eventId: eventId,
      mediaType: mediaType,
    );

    // Show "Missed Call" like a chat notification (same style, avatar and name).
    await ChatNotificationHandler.showChatNotification(
      senderPubkey: senderPubkey,
      senderName: senderName,
      message: missedCallNotificationText(mediaType),
      showActions: true,
      replyOnly: true,
      bypassMute: true,
      messageId: eventId,
      pluginInstance: cancelPlugin,
      nameHint: ChatNotificationHandler.pushNameHint(message.data),
      avatarHint: ChatNotificationHandler.pushAvatarHint(message.data),
    );
    return;
  }

  // Leave the raw gift wrap for the main isolate. It re-verifies and persists
  // the message when the app is opened; this isolate only needs the preview.
  if (ephemeralPubkey.isNotEmpty && ciphertext.isNotEmpty) {
    try {
      await BgInbox.writePendingMessage(
        eventId: eventId,
        ephemeralPubkey: ephemeralPubkey,
        ciphertext: ciphertext,
      );
    } catch (e) {
      debugPrint('[BgFcm] spool failed | $e');
    }
  }

  final settingsBox = await Hive.openBox('settings');
  final myPrivkey = await SecureIdentitySecretStore.readPrivkeySafe();
  final myPubkey = settingsBox.get('my_pubkey', defaultValue: '') as String;

  String plaintext = 'You have a new message';
  String rumorId = '';
  // The FCM payload's senderPubkey is untrusted. Prefer the one authenticated
  // by the Seal, so background read markers match the saved message's peer.
  String verifiedSenderPubkey = senderPubkey;
  if (ciphertext.isNotEmpty && myPrivkey.isNotEmpty) {
    try {
      if (ephemeralPubkey.isNotEmpty) {
        final giftWrapEvent = {
          'pubkey': ephemeralPubkey,
          'content': ciphertext,
          'kind': 1059,
        };
        final nip17Result = await Nip17.unwrap(
          giftWrapEvent: giftWrapEvent,
          receiverPrivkey: myPrivkey,
          receiverPubkey: myPubkey,
        );
        verifiedSenderPubkey = nip17Result.senderPubkey;
        if (nip17Result.rumorKind == Nip17.kindFile) {
          final file = FileMessage.parse(
            content: nip17Result.plaintext,
            tags: nip17Result.rumorTags,
          );
          if (file == null) return;
          plaintext = file.previewLabel;
        } else if (nip17Result.rumorKind != Nip17.kindRumor) {
          return;
        } else if (nip17Result.plaintext.isNotEmpty) {
          plaintext = nip17Result.plaintext;
        }
        rumorId = nip17Result.rumorId;
      } else {
        final decrypted = Nip04.decrypt(ciphertext, myPrivkey, senderPubkey);
        if (decrypted.isNotEmpty) plaintext = decrypted;
      }
    } catch (e) {
      debugPrint('[BgFcm] decode failed | $e');
    }
  }

  // Mute follows the pubkey authenticated by the Seal, not the untrusted
  // sender field in the push payload. A muted chat stays quiet, but the unread
  // marker and dedup flag are still recorded: the message must arrive and show
  // as unread even while its notification is suppressed.
  await ChatMuteStore.ensureOpenBackground();
  final bool messageMuted =
      ChatMuteStore.isMuted(verifiedSenderPubkey, cleanupExpired: false);

  await settingsBox.put('notified_$eventId', true);

  if (rumorId.isNotEmpty) {
    try {
      await BgInbox.addUnread(verifiedSenderPubkey, rumorId);
    } catch (e) {
      debugPrint('[BgFcm] record failed | $e');
    }
  }

  if (messageMuted) return;

  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(const InitializationSettings(
    android: AndroidInitializationSettings('@drawable/ic_stat_chatme'),
  ));

  await ChatNotificationHandler.showChatNotification(
    senderPubkey: senderPubkey,
    senderName: senderName,
    message: plaintext,
    showActions: true,
    messageId: ChatNotificationHandler.notificationMessageId(
      rumorId: rumorId,
      eventId: eventId,
    ),
    mutePeerPubkey: verifiedSenderPubkey,
    pluginInstance: plugin,
    nameHint: ChatNotificationHandler.pushNameHint(message.data),
    avatarHint: ChatNotificationHandler.pushAvatarHint(message.data),
  );
}

class ChatNotificationHandler {
  // Channel & action constants
  static const String channelId = 'chat_me_urgent_channel_v2';
  static const String channelName = 'Messages & Calls';
  static const String channelDescription = 'Notifications for chats and calls';
  static const String replyActionId = 'REPLY_ACTION';
  static const String markReadActionId = 'MARK_READ_ACTION';

  // Notification grouping (all chat notifications share a single group)
  static const String groupKey = 'chatme_chat_group';
  static const int summaryNotificationId = 999999;

  /// Pubkey of the chat room currently open. Used to suppress notifications
  /// for messages from that peer when the app is in foreground.
  static String? activeChatPubkey;

  /// Returns true if a notification from this sender should be suppressed
  /// because the user is already viewing the chat in foreground.
  static bool shouldSuppressNotification(String senderPubkey) {
    if (activeChatPubkey == null) return false;
    if (senderPubkey != activeChatPubkey) return false;
    final state = WidgetsBinding.instance.lifecycleState;
    return state == AppLifecycleState.resumed;
  }

  /// Handle foreground FCM message for chat.
  static Future<void> handleForegroundMessage(
    RemoteMessage message,
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    final senderPubkey = message.data['senderPubkey'] ?? '';
    final senderName = message.data['senderName'] ?? 'New Message';
    final body = message.notification?.body ?? message.data['body'] ?? '';
    final eventId = message.data['eventId'] ?? '';
    final ciphertext = message.data['ciphertext'] ?? '';
    final ephemeralPubkey = message.data['ephemeralPubkey'] ?? '';
    final fcmType = message.data['type'] ?? '';

    // During the initial sync the relay pipeline owns notifications: it tells
    // restored history (silent) from live messages (alert). Stay quiet here so
    // the same push is not alerted twice. Calls are the exception.
    if (SyncGate.isActive && fcmType != 'call' && fcmType != 'call_cancel') {
      return;
    }

    // The ringing notification and the relay signal own the live call path.
    if (fcmType == 'call') return;

    // A cancel always dismisses the ringing notification, even when the local
    // teardown already claimed the dedup flag.
    if (fcmType == 'call_cancel') {
      try {
        await plugin.cancel(CallNotificationHandler.incomingCallNotificationId);
      } catch (_) {}

      final bool alreadyNotified;
      if (eventId.isEmpty) {
        alreadyNotified = false;
      } else {
        final settingsBox = Hive.box('settings');
        alreadyNotified = settingsBox.get('notified_$eventId') == true;
        if (!alreadyNotified) {
          await settingsBox.put('notified_$eventId', true);
        }
      }
      if (alreadyNotified) return;

      // The background isolate records this note, but it is not invoked while
      // the app is foregrounded. Keep the same fallback here so the room bubble
      // can still be rebuilt if the relay hangup signal is missed.
      if (senderPubkey.isNotEmpty && eventId.isNotEmpty) {
        // Keep the media from the push so a cold-start rebuild still knows
        // this was a video call.
        await BgInbox.recordMissedCall(
          senderPubkey,
          eventId: eventId,
          mediaType: CallMediaType.fromWire(message.data['mediaType']),
        );
      }
      return;
    }

    if (eventId.isNotEmpty) {
      try {
        if (Hive.box('settings').get('notified_$eventId') == true) {
          return;
        }
      } catch (_) {}
    }

    // The FCM event id is a fresh Gift Wrap id on every retry; the Rumor id
    // inside it is what identifies the message for the notification stack.
    // Prefer the Seal-authenticated sender for mute checks when available.
    String rumorId = '';
    String verifiedSenderPubkey = senderPubkey;
    if (ephemeralPubkey.isNotEmpty && ciphertext.isNotEmpty) {
      try {
        final settingsBox = Hive.box('settings');
        final myPrivkey = await SecureIdentitySecretStore.readPrivkeySafe();
        final myPubkey =
            settingsBox.get('my_pubkey', defaultValue: '') as String;
        if (myPrivkey.isNotEmpty) {
          final result = await Nip17.unwrap(
            giftWrapEvent: {
              'pubkey': ephemeralPubkey,
              'content': ciphertext,
              'kind': 1059,
            },
            receiverPrivkey: myPrivkey,
            receiverPubkey: myPubkey,
          );
          rumorId = result.rumorId;
          if (result.senderPubkey.isNotEmpty) {
            verifiedSenderPubkey = result.senderPubkey;
          }
        }
      } catch (_) {}
    }

    if (senderPubkey.isNotEmpty && body.isNotEmpty) {
      // Claim the event only when a notification is really attempted. The
      // worker sends data-only pushes, so this path shows nothing and the
      // relay delivery must stay free to notify the user.
      if (eventId.isNotEmpty) {
        try {
          await Hive.box('settings').put('notified_$eventId', true);
        } catch (_) {}
      }

      await showChatNotification(
        senderPubkey: senderPubkey,
        senderName: senderName,
        message: body,
        messageId: notificationMessageId(
          rumorId: rumorId,
          eventId: eventId,
        ),
        mutePeerPubkey: verifiedSenderPubkey,
        pluginInstance: plugin,
        nameHint: pushNameHint(message.data),
        avatarHint: pushAvatarHint(message.data),
      );
    }
  }

  /// The sender's own name from a push, or null when it carries none. A
  /// legacy cancel push using the fixed "ChatMe" label never hints.
  static String? pushNameHint(Map<String, dynamic> data) {
    final name = data['senderName'];
    if (name is! String || name.trim().isEmpty) return null;
    final trimmed = name.trim();
    if (trimmed.toLowerCase() == 'chatme') return null;
    return trimmed;
  }

  /// The sender's avatar URL carried by a push, or null when absent or malformed.
  static String? pushAvatarHint(Map<String, dynamic> data) {
    final avatar = data['senderAvatar'];
    if (avatar is! String || avatar.trim().isEmpty) return null;
    return NotificationProfile.cleanAvatarHint(avatar);
  }

  /// Stable notification ID derived from pubkey (survives app restarts).
  static int notificationId(String pubkey) {
    final digest = sha256.convert(utf8.encode(pubkey)).bytes;
    return ((digest[0] << 24) |
                (digest[1] << 16) |
                (digest[2] << 8) |
                digest[3])
            .abs() %
        1000000;
  }

  /// One message keeps one stack entry even when a retry gets a new wrap id.
  static String notificationMessageId({
    required String rumorId,
    required String eventId,
  }) =>
      rumorId.isNotEmpty ? rumorId : eventId;

  /// Show a chat notification with MessagingStyle stacking. The stack holds
  /// every unread message of the contact until the chat is read or replied
  /// to, [messageId] being what tells one message from another.
  /// Name + avatar are resolved with the same rules as the in-app UI.
  static Future<void> showChatNotification({
    required String senderPubkey,
    required String senderName,
    required String message,
    required String messageId,
    bool showActions = true,
    bool replyOnly = false,
    bool bypassMute = false,
    String? mutePeerPubkey,
    FlutterLocalNotificationsPlugin? pluginInstance,
    String? nameHint,
    String? avatarHint,
  }) async {
    final peerPubkey = mutePeerPubkey ?? senderPubkey;
    if (shouldSuppressNotification(peerPubkey)) {
      return;
    }
    if (!bypassMute) {
      await ChatMuteStore.ensureOpenBackground();
      if (ChatMuteStore.isMuted(peerPubkey, cleanupExpired: false)) {
        return;
      }
    }

    // The push payload's senderPubkey is untrusted. Once the Seal has
    // authenticated the sender, the whole notification (stack, id, payload
    // used by Mark as Read / Reply, and shortcut) belongs to that peer.
    final profile = await NotificationProfile.resolve(
      peerPubkey,
      nameHint: nameHint,
      avatarHint: avatarHint,
    );
    final String displayName = profile.name;
    final ByteArrayAndroidIcon? avatarIcon = profile.avatarPng != null
        ? ByteArrayAndroidIcon(profile.avatarPng!)
        : null;

    final int notifId = notificationId(peerPubkey);

    final NotificationEntry entry = NotificationEntry(
      sender: displayName,
      message: message,
      timeMs: DateTime.now().millisecondsSinceEpoch,
    );
    final List<NotificationEntry> stack = await _stackWith(
      peerPubkey,
      messageId.isNotEmpty ? messageId : '${entry.timeMs}',
      entry,
    );

    final List<Message> styleMessages = stack
        .map((item) => Message(
              item.message,
              DateTime.fromMillisecondsSinceEpoch(item.timeMs),
              item.isMe
                  ? null
                  : Person(
                      name: item.sender,
                      key: peerPubkey,
                      important: false,
                      icon: avatarIcon,
                    ),
            ))
        .toList();

    final MessagingStyleInformation messagingStyle = MessagingStyleInformation(
      const Person(name: 'You', key: 'me'),
      groupConversation: false,
      messages: styleMessages,
    );

    await ShortcutHelper.pushConversationShortcut(
      id: peerPubkey,
      name: displayName,
      avatarBytes: profile.avatarPng,
    );

    // Action: inline reply
    const AndroidNotificationAction replyAction = AndroidNotificationAction(
      replyActionId,
      'Reply',
      inputs: [AndroidNotificationActionInput(label: 'Message')],
      showsUserInterface: false,
      cancelNotification: false,
    );

    // Action: mark as read
    const AndroidNotificationAction markReadAction = AndroidNotificationAction(
      markReadActionId,
      'Mark as Read',
      showsUserInterface: false,
      cancelNotification: true,
    );

    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.private,
      styleInformation: messagingStyle,
      actions: showActions
          ? (replyOnly ? [replyAction] : [replyAction, markReadAction])
          : [],
      groupKey: groupKey,
      icon: '@drawable/ic_stat_chatme',
      color: ChatmeColors.notificationAccent,
      shortcutId: 'chat_shortcut_$peerPubkey',
      autoCancel: true,
      ongoing: false,
      onlyAlertOnce: false,
      // The summary must stay quiet; the conversation notifications are the
      // only ones that may alert. This does not change a chat shown alone.
      groupAlertBehavior: GroupAlertBehavior.children,
    );

    final NotificationDetails details =
        NotificationDetails(android: androidDetails);

    if (pluginInstance != null) {
      try {
        await pluginInstance.show(notifId, displayName, message, details,
            payload: peerPubkey);
      } catch (e) {
        debugPrint('[Notification] Show failed | $e');
      }

      // Keep the grouped inbox in sync on every path, including the
      // background FCM isolate that never goes through NotificationHandler.
      await showSummaryIfNeeded(pluginInstance);
    }
  }

  /// Adds [entry] to the stack of [senderPubkey] and returns the whole stack.
  /// If the stack cannot be stored, the new message is still shown alone.
  static Future<List<NotificationEntry>> _stackWith(
    String senderPubkey,
    String key,
    NotificationEntry entry,
  ) async {
    try {
      await BgInbox.addToStack(senderPubkey, key, entry);
      return await BgInbox.stackOf(senderPubkey);
    } catch (e) {
      debugPrint('[Notification] Stack unavailable | $e');
      return [entry];
    }
  }

  static Future<void> _clearStack(String senderPubkey) async {
    try {
      await BgInbox.clearStack(senderPubkey);
    } catch (e) {
      debugPrint('[Notification] Stack clear failed | $e');
    }
  }

  /// Show or update the group summary.
  ///
  /// The summary is one inbox for every conversation with unread messages: one
  /// line per conversation, newest first. Android already shows the app name
  /// above it, so the title is the newest line instead of a second "ChatMe".
  /// It is silent and updated in place: the conversation notifications remain
  /// the only ones that alert.
  ///
  /// When [publishSummary] is false, stale summaries are still removed but an
  /// empty one is never published over a single remaining conversation.
  /// Existing grouped summaries for 2+ conversations are refreshed so a cleared
  /// room does not leave stale lines behind.
  static Future<void> showSummaryIfNeeded(
    FlutterLocalNotificationsPlugin plugin, {
    bool publishSummary = true,
  }) async {
    final List<NotificationEntry> latest;
    try {
      latest = await BgInbox.latestPerConversation();
    } catch (e) {
      debugPrint('[Notification] Summary read failed | $e');
      return;
    }

    // One conversation keeps the plain chat notification, without a wrapper.
    if (latest.length < 2) {
      try {
        await plugin.cancel(summaryNotificationId);
      } catch (e) {
        debugPrint('[Notification] Summary clear failed | $e');
      }
      return;
    }

    if (!publishSummary) {
      // Opening a room should not re-alert, but it must not leave an old
      // grouped summary showing a conversation the user already read.
      // Refresh only when a summary is already active; if we cannot tell,
      // fall through to a silent refresh rather than leaving stale content.
      try {
        final active = await plugin.getActiveNotifications();
        final hasSummary = active.any((n) => n.id == summaryNotificationId);
        if (!hasSummary) return;
      } catch (_) {
        // Fall through to a silent refresh.
      }
    }

    final preview = NotificationSummary.previewFor(latest);
    if (preview == null) return;

    final AndroidNotificationDetails summaryDetails =
        AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      groupKey: groupKey,
      setAsGroupSummary: true,
      styleInformation:
          InboxStyleInformation(NotificationSummary.linesFor(latest)),
      icon: '@drawable/ic_stat_chatme',
      color: ChatmeColors.notificationAccent,
      autoCancel: true,
      silent: true,
      onlyAlertOnce: true,
      groupAlertBehavior: GroupAlertBehavior.children,
    );

    try {
      await plugin.show(
        summaryNotificationId,
        preview.title,
        preview.body,
        NotificationDetails(android: summaryDetails),
      );
    } catch (e) {
      debugPrint('[Notification] Summary show failed | $e');
    }
  }

  /// Appends the user's inline reply to the existing chat notification and
  /// updates it in place (same notification id). This stops the Android
  /// RemoteInput spinner while keeping the notification visible with a "You"
  /// line, matching MessagingStyle direct-reply behavior. No cancel, no stack
  /// clear. Does nothing when the notification is no longer in the panel, so a
  /// dismissed or already read chat is not brought back by a late reply.
  static Future<void> appendReplyMessage({
    required String peerPubkey,
    required String replyText,
    FlutterLocalNotificationsPlugin? plugin,
  }) async {
    final notifier = plugin ?? FlutterLocalNotificationsPlugin();
    if (plugin == null) {
      try {
        await notifier.initialize(const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_chatme'),
        ));
      } catch (e) {
        debugPrint('[Notification] Reply-update init failed | $e');
      }
    }

    final int notifId = notificationId(peerPubkey);
    try {
      final active = await notifier.getActiveNotifications();
      if (!active.any((n) => n.id == notifId)) return;
    } catch (e) {
      debugPrint('[Notification] Reply-update active check failed | $e');
    }

    List<NotificationEntry> stack;
    try {
      stack = await BgInbox.stackOf(peerPubkey);
    } catch (e) {
      debugPrint('[Notification] Reply-update read failed | $e');
      stack = const [];
    }

    final entry = NotificationEntry(
      sender: 'You',
      message: replyText,
      timeMs: DateTime.now().millisecondsSinceEpoch,
      isMe: true,
    );
    try {
      await BgInbox.addToStack(
        peerPubkey,
        'reply_${entry.timeMs}',
        entry,
      );
      stack = await BgInbox.stackOf(peerPubkey);
    } catch (e) {
      debugPrint('[Notification] Reply-update stack failed | $e');
      stack = [...stack, entry];
    }

    final profile = await NotificationProfile.resolve(peerPubkey);
    final String displayName = profile.name;
    final ByteArrayAndroidIcon? avatarIcon = profile.avatarPng != null
        ? ByteArrayAndroidIcon(profile.avatarPng!)
        : null;

    final List<Message> styleMessages = stack
        .map((item) => Message(
              item.message,
              DateTime.fromMillisecondsSinceEpoch(item.timeMs),
              item.isMe
                  ? null
                  : Person(
                      name: item.sender,
                      key: peerPubkey,
                      important: false,
                      icon: avatarIcon,
                    ),
            ))
        .toList();

    final messagingStyle = MessagingStyleInformation(
      const Person(name: 'You', key: 'me'),
      groupConversation: false,
      messages: styleMessages,
    );

    const AndroidNotificationAction replyAction = AndroidNotificationAction(
      replyActionId,
      'Reply',
      inputs: [AndroidNotificationActionInput(label: 'Message')],
      showsUserInterface: false,
      cancelNotification: false,
    );
    const AndroidNotificationAction markReadAction = AndroidNotificationAction(
      markReadActionId,
      'Mark as Read',
      showsUserInterface: false,
      cancelNotification: true,
    );

    final androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.private,
      styleInformation: messagingStyle,
      actions: const [replyAction, markReadAction],
      groupKey: groupKey,
      icon: '@drawable/ic_stat_chatme',
      color: ChatmeColors.notificationAccent,
      shortcutId: 'chat_shortcut_$peerPubkey',
      autoCancel: true,
      ongoing: false,
      onlyAlertOnce: true,
      groupAlertBehavior: GroupAlertBehavior.children,
    );

    try {
      await notifier.show(
        notifId,
        displayName,
        stack.last.message,
        NotificationDetails(android: androidDetails),
        payload: peerPubkey,
      );
    } catch (e) {
      debugPrint('[Notification] Reply-update show failed | $e');
    }
  }

  /// Dismiss notification for a specific contact.
  ///
  /// Set [publishSummary] to false when the user is only opening a room, so the
  /// grouped summary is not published again after its child is cancelled.
  static Future<void> clearNotification(
    String senderPubkey,
    FlutterLocalNotificationsPlugin plugin, {
    bool publishSummary = true,
  }) async {
    final int notifId = notificationId(senderPubkey);
    await plugin.cancel(notifId);
    await _clearStack(senderPubkey);
    await showSummaryIfNeeded(plugin, publishSummary: publishSummary);
  }

  /// Dismiss all chat notifications.
  static Future<void> clearAllNotifications(
      FlutterLocalNotificationsPlugin plugin) async {
    await plugin.cancelAll();
    try {
      await BgInbox.clearAllStacks();
    } catch (e) {
      debugPrint('[Notification] Stack clear failed | $e');
    }
  }
}
