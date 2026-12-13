import 'call_media_type.dart';

/// Parsed contents of a locally generated call bubble.
///
/// The persisted plaintext format is:
///
///     [CALL]:<direction>:<media>:duration:<seconds>
///
/// `direction` is `incoming`, `outgoing` or `missed`. The media slot was
/// always written as `voice` before video calls existed, so rows from older
/// versions parse as [CallMediaType.voice] without a migration.
class CallBubblePayload {
  const CallBubblePayload({
    required this.direction,
    required this.mediaType,
    required this.durationSeconds,
  });

  static const String prefix = '[CALL]:';

  final String direction;
  final CallMediaType mediaType;
  final int durationSeconds;

  bool get isMissed => direction == 'missed';
  bool get isIncoming => direction == 'incoming';

  static bool looksLikeCall(String text) => text.startsWith(prefix);

  /// Returns `null` when [text] is not a call bubble.
  ///
  /// Malformed call bubbles still return a payload with safe defaults so a
  /// single bad row cannot make the chat list or room throw.
  static CallBubblePayload? tryParse(String text) {
    if (!looksLikeCall(text)) return null;

    final parts = text.split(':');
    final direction =
        parts.length > 1 && parts[1].isNotEmpty ? parts[1] : 'outgoing';
    final mediaType =
        CallMediaType.fromWire(parts.length > 2 ? parts[2] : null);
    final durationSeconds =
        parts.length > 4 ? int.tryParse(parts[4]) ?? 0 : 0;

    return CallBubblePayload(
      direction: direction,
      mediaType: mediaType,
      durationSeconds: durationSeconds,
    );
  }

  String encode() =>
      '$prefix$direction:${mediaType.wireValue}:duration:$durationSeconds';
}
