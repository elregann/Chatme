import 'call_media_type.dart';
import 'call_video_quality.dart';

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
/// Voice returns the unchanged audio-only map, so the voice path never depends
/// on [quality]. Video adds the front camera at the size chosen by [quality].
Map<String, dynamic> callMediaConstraints(
  CallMediaType mediaType, {
  bool web = false,
  CallVideoQuality quality = CallVideoQuality.auto,
}) {
  if (!mediaType.isVideo) {
    return {
      'audio': web ? _webAudioConstraints : voiceAudioConstraints,
      'video': false,
    };
  }

  // Browsers accept the explicit ideal form. The native plugin reads a bare
  // number reliably; its nested `ideal` parsing is not dependable.
  final video = web
      ? <String, dynamic>{
          'facingMode': 'user',
          'width': {'ideal': quality.width},
          'height': {'ideal': quality.height},
          'frameRate': {'ideal': quality.frameRate},
        }
      : <String, dynamic>{
          'facingMode': 'user',
          'width': quality.width,
          'height': quality.height,
          'frameRate': quality.frameRate,
        };

  return {
    'audio': web ? _webAudioConstraints : voiceAudioConstraints,
    'video': video,
  };
}

/// SDP options used by both `createOffer` and `createAnswer`.
Map<String, dynamic> callOfferOptions(CallMediaType mediaType) {
  return {
    'offerToReceiveAudio': true,
    'offerToReceiveVideo': mediaType.isVideo,
  };
}
