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
