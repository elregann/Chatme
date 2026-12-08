import 'package:flutter/material.dart';

import 'call_media_type.dart';

/// The single icon used by every call summary surface: the room bubble, the
/// chat-list preview and the call history.
///
/// Voice calls keep the existing direction arrows. Video calls replace the
/// arrow with a camera icon; the surrounding UI still keeps the direction in
/// its label and colour, so replacing the arrow does not lose information.
IconData callIconFor({
  required String direction,
  required CallMediaType mediaType,
}) {
  final bool isMissed = direction == 'missed';

  if (mediaType.isVideo) {
    return isMissed ? Icons.videocam_off : Icons.videocam;
  }
  if (isMissed) return Icons.call_missed;
  if (direction == 'incoming') return Icons.call_received;
  return Icons.call_made;
}
