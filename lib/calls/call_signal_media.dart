import 'call_media_type.dart';

/// Media type carried by an offer, answer or hangup signal.
///
/// Signals from older clients do not have the field at all; those calls are
/// voice by definition, so a missing value is never an error.
CallMediaType callMediaTypeFromSignal(Object? signal) {
  if (signal is! Map) return CallMediaType.voice;
  return CallMediaType.fromWire(signal['mediaType'] ?? signal['media_type']);
}

/// Camera state carried by an offer, answer or camera signal.
///
/// Returns `null` when the signal says nothing, so the manager can keep the
/// previous value instead of guessing.
bool? cameraEnabledFromSignal(Object? signal) {
  if (signal is! Map) return null;
  final value = signal['cameraOn'] ?? signal['enabled'];
  return value is bool ? value : null;
}

/// The hangup signal for a call of [mediaType].
///
/// The media type rides along so the cancel push for a caller who gave up can
/// say missed video call instead of always saying voice.
Map<String, dynamic> hangupSignal(CallMediaType mediaType) =>
    {'type': 'hangup', 'mediaType': mediaType.wireValue};

/// The hangup the call UI sends when the user ends the call, or `null` when
/// there is nothing to send.
///
/// A timeout close is not a user action: [CallManager] owns that hangup so the
/// receiver does not get two cancel pushes. Everything else carries the media
/// type of the call, including a caller who gives up before it is answered.
Map<String, dynamic>? userEndCallSignal(
  CallMediaType mediaType, {
  required bool isTimeout,
}) {
  if (isTimeout) return null;
  return hangupSignal(mediaType);
}
