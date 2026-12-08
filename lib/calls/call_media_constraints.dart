import 'call_media_type.dart';

/// The audio constraints every call has always used.
///
/// Kept in a function-free constant so the voice path can keep passing exactly
/// the same map it passed before video calls existed.
const Map<String, dynamic> voiceAudioConstraints = {
  'echoCancellation': {'exact': true},
  'noiseSuppression': {'exact': true},
  'autoGainControl': {'exact': true},
  'channelCount': {'ideal': 1},
  'sampleRate': {'ideal': 48000},
  'sampleSize': {'ideal': 16},
  'latency': {'ideal': 0.01},
};

const Map<String, dynamic> _webAudioConstraints = {
  'echoCancellation': true,
  'noiseSuppression': true,
  'autoGainControl': true,
};

/// Constraints for `getUserMedia`.
///
/// Voice returns the unchanged audio-only map. Video adds the front camera,
/// with a modest resolution that keeps the first frame quick on mobile data.
Map<String, dynamic> callMediaConstraints(
  CallMediaType mediaType, {
  bool web = false,
}) {
  if (!mediaType.isVideo) {
    return {
      'audio': web ? _webAudioConstraints : voiceAudioConstraints,
      'video': false,
    };
  }

  return {
    'audio': web ? _webAudioConstraints : voiceAudioConstraints,
    'video': {
      'facingMode': 'user',
      'width': {'ideal': 1280},
      'height': {'ideal': 720},
      'frameRate': {'ideal': 30},
    },
  };
}

/// SDP options used by both `createOffer` and `createAnswer`.
Map<String, dynamic> callOfferOptions(CallMediaType mediaType) {
  return {
    'offerToReceiveAudio': true,
    'offerToReceiveVideo': mediaType.isVideo,
  };
}
