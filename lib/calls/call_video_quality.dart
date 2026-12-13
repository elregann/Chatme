/// The video size Chatme asks the camera for during a call.
///
/// The list is deliberately short: every entry is a size cameras and the
/// WebRTC encoder handle well. [auto] is the default and uses a balanced
/// 540p profile, which keeps calls stable on mobile data without looking soft.
enum CallVideoQuality {
  auto(
    id: 'auto',
    label: 'Auto',
    width: 960,
    height: 540,
    frameRate: 24,
    description: 'Balanced quality for stable calls.',
  ),
  p360(
    id: '360p',
    label: '360p',
    width: 640,
    height: 360,
    frameRate: 24,
    description: 'Smallest video, best for weak or expensive data.',
  ),
  p480(
    id: '480p',
    label: '480p',
    width: 854,
    height: 480,
    frameRate: 24,
    description: 'A little sharper than 360p, still light on data.',
  ),
  p720(
    id: '720p',
    label: '720p',
    width: 1280,
    height: 720,
    frameRate: 30,
    description: 'Sharp HD video, uses more data and battery.',
  ),
  p1080(
    id: '1080p',
    label: '1080p',
    width: 1920,
    height: 1080,
    frameRate: 30,
    description: 'Sharpest video, uses the most data and battery.',
  );

  const CallVideoQuality({
    required this.id,
    required this.label,
    required this.width,
    required this.height,
    required this.frameRate,
    required this.description,
  });

  /// Stable value written to local storage. Never derive it from [label].
  final String id;
  final String label;
  final int width;
  final int height;
  final int frameRate;
  final String description;

  /// The height-based name, for example `540p`.
  String get resolution => '${height}p';

  /// Short text for a settings row, for example `Auto · 540p`.
  String get summary => '$label · $resolution';

  /// Resolves a stored [id], falling back to [auto] for missing or old data.
  static CallVideoQuality fromId(Object? id) {
    for (final quality in values) {
      if (quality.id == id) return quality;
    }
    return auto;
  }
}
