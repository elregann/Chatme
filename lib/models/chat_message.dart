// chat_message.dart

import 'package:hive/hive.dart';
import '../core/crypto/nip17_file.dart';
import '../services/app_settings.dart';

part 'chat_message.g.dart';

@HiveType(typeId: 1)
class ChatMessage {
  /// Canonical message ID.
  ///
  /// For NIP-17 messages, this is the **Rumor ID** (kind 14), which is
  /// stable across both sender and receiver. For legacy NIP-04 messages,
  /// this is the kind-4 event ID. For temporary/offline messages, this is
  /// a local placeholder prefixed with `temp_` or `pending_`.
  @HiveField(0) final String id;

  @HiveField(1) final String senderPubkey;
  @HiveField(2) final String receiverPubkey;
  @HiveField(3) final String content;
  @HiveField(4) final String plaintext;
  @HiveField(5) final int timestamp;
  @HiveField(6) String status;
  @HiveField(7) final String chatKey;
  @HiveField(8) final String? replyToId;
  @HiveField(9) final String? replyToContent;
  @HiveField(10, defaultValue: {}) Map<String, String> reactions;
  @HiveField(11, defaultValue: '') final String? replyToSenderPubkey;

  /// The event ID of the outer NIP-17 Gift Wrap (kind 1059) that carried
  /// this message. It is used **only** to match `["OK", <id>, true]`
  /// acknowledgements from relays — the gift-wrap ID changes every time a
  /// message is re-sent with a fresh ephemeral key, so it must never be
  /// used as a stable identifier.
  ///
  /// Empty for legacy NIP-04 messages and for local pending messages that
  /// have not yet been wrapped.
  @HiveField(12, defaultValue: '') final String giftWrapId;

  @HiveField(13, defaultValue: {}) Map<String, String> pendingReactions;

  /// Kind 15 file details (see [FileMessage.toMap]). Empty for text messages.
  @HiveField(14, defaultValue: {}) final Map<String, String> file;

  /// Where the decrypted file lives in the app folder. Empty until downloaded.
  @HiveField(15, defaultValue: '') final String localPath;

  /// Stable, locally generated identity of this message.
  ///
  /// This is the Hive storage key suffix and the Flutter render key. It is
  /// created when the bubble is first shown (as `temp_<millis>`) and **never
  /// changes**. [id] starts out equal to it for a local send, then becomes the
  /// canonical Nostr Rumor ID once wrapping finishes; keeping the two apart
  /// lets that swap be a single in-place `put` instead of write-new/delete-old.
  ///
  /// Empty for messages that came from a relay and for legacy rows written
  /// before this field existed — in both cases the storage key falls back to
  /// [id], which is already stable for those messages.
  @HiveField(16, defaultValue: '') final String localId;

  ChatMessage({
    required this.id,
    required this.senderPubkey,
    required this.receiverPubkey,
    required this.content,
    required this.plaintext,
    required this.timestamp,
    this.status = 'sent',
    required this.chatKey,
    this.replyToId,
    this.replyToContent,
    this.reactions = const {},
    this.replyToSenderPubkey,
    this.giftWrapId = '',
    this.pendingReactions = const {},
    this.file = const {},
    this.localPath = '',
    this.localId = '',
  });

  ChatMessage copyWithStatus(String newStatus) {
    return copyWith(status: newStatus);
  }

  ChatMessage copyWith({
    String? id,
    String? senderPubkey,
    String? receiverPubkey,
    String? content,
    String? plaintext,
    int? timestamp,
    String? status,
    String? chatKey,
    String? replyToId,
    String? replyToContent,
    Map<String, String>? reactions,
    String? replyToSenderPubkey,
    String? giftWrapId,
    Map<String, String>? pendingReactions,
    Map<String, String>? file,
    String? localPath,
    String? localId,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      senderPubkey: senderPubkey ?? this.senderPubkey,
      receiverPubkey: receiverPubkey ?? this.receiverPubkey,
      content: content ?? this.content,
      plaintext: plaintext ?? this.plaintext,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      chatKey: chatKey ?? this.chatKey,
      replyToId: replyToId ?? this.replyToId,
      replyToContent: replyToContent ?? this.replyToContent,
      reactions: reactions ?? Map.from(this.reactions),
      replyToSenderPubkey: replyToSenderPubkey ?? this.replyToSenderPubkey,
      giftWrapId: giftWrapId ?? this.giftWrapId,
      pendingReactions: pendingReactions ?? Map.from(this.pendingReactions),
      file: file ?? this.file,
      localPath: localPath ?? this.localPath,
      localId: localId ?? this.localId,
    );
  }

  void addReaction(String senderPubkey, String emoji) {
    reactions[senderPubkey] = emoji;
  }

  bool get hasFile => file.isNotEmpty;

  FileMessage? get fileMessage => hasFile ? FileMessage.fromMap(file) : null;

  bool get isVoiceNote => (file['type'] ?? '').startsWith('audio/');

  bool get isImage => (file['type'] ?? '').startsWith('image/');

  bool get isVideo => (file['type'] ?? '').startsWith('video/');

  /// True when this file has to be opened with the chunked reader.
  bool get isStreamedFile =>
      (file['alg'] ?? FileMessage.plainAlgorithm) == FileMessage.chunkedAlgorithm;

  /// Width over height of a picture, kept inside a range that keeps the chat
  /// readable. A square when the sender gave no size.
  double get imageAspectRatio {
    final size = FileMessage.parseDim(file['dim']);
    if (size == null) return 1.0;
    return (size.width / size.height).clamp(0.4, 2.5).toDouble();
  }

  ({int width, int height})? get imageSize => FileMessage.parseDim(file['dim']);

  int? get fileDurationSeconds => int.tryParse(file['duration'] ?? '');

  String? get fileWaveform {
    final value = file['waveform'];
    if (value == null || value.isEmpty) return null;
    return value;
  }

  int? get fileSize {
    // A streamed file carries the size before encryption in psize, which is
    // what the receiver actually writes to disk.
    final plain = int.tryParse(file['psize'] ?? '');
    if (plain != null) return plain;
    return int.tryParse(file['size'] ?? '');
  }

  /// A file message that is still on this phone only: it has no address yet.
  bool get needsUpload => hasFile && fileMessage == null;

  bool get isDownloaded => localPath.isNotEmpty;

  bool get isMe => senderPubkey == AppSettings.instance.myPubkey;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'senderPubkey': senderPubkey,
      'receiverPubkey': receiverPubkey,
      'content': content,
      'plaintext': plaintext,
      'timestamp': timestamp,
      'status': status,
      'chatKey': chatKey,
      'replyToId': replyToId,
      'replyToContent': replyToContent,
      'reactions': reactions,
      'replyToSenderPubkey': replyToSenderPubkey,
      'giftWrapId': giftWrapId,
      'pendingReactions': pendingReactions,
      'file': file,
      'localPath': localPath,
      'localId': localId,
    };
  }

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
    return ChatMessage(
      id: map['id'],
      senderPubkey: map['senderPubkey'],
      receiverPubkey: map['receiverPubkey'],
      content: map['content'],
      plaintext: map['plaintext'],
      timestamp: map['timestamp'],
      status: map['status'] ?? 'sent',
      chatKey: map['chatKey'],
      replyToId: map['replyToId'],
      replyToContent: map['replyToContent'],
      reactions: Map<String, String>.from(map['reactions'] ?? {}),
      replyToSenderPubkey: map['replyToSenderPubkey'],
      giftWrapId: map['giftWrapId'] ?? '',
      pendingReactions: Map<String, String>.from(map['pendingReactions'] ?? {}),
      file: Map<String, String>.from(map['file'] ?? {}),
      localPath: map['localPath'] ?? '',
      localId: map['localId'] ?? '',
    );
  }
}