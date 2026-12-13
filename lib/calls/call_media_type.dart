/// The media carried by a call.
///
/// The lowercase [wireValue] is what call bubbles and call-log rows persist.
/// Keeping the default as [voice] means every older row that only knows about
/// voice calls keeps rendering exactly as it did before video calls existed.
enum CallMediaType {
  voice('voice'),
  video('video');

  const CallMediaType(this.wireValue);

  final String wireValue;

  bool get isVideo => this == CallMediaType.video;

  /// Parses a persisted media value.
  ///
  /// Missing, unknown and legacy values fall back to [voice] so old history is
  /// never hidden or mislabelled as a video call.
  static CallMediaType fromWire(Object? value) {
    if (value is String && value.trim().toLowerCase() == video.wireValue) {
      return video;
    }
    return voice;
  }
}
