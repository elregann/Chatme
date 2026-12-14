bool shouldUseProximityScreenOff({
  required bool isWeb,
  required bool isVideo,
  required bool speakerOn,
}) {
  return !isWeb && !isVideo && !speakerOn;
}
