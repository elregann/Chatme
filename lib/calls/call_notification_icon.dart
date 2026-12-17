import 'call_media_type.dart';

/// Drawable resource names for the small status-bar icon of a call
/// notification.
const String voiceCallNotificationIcon = '@drawable/ic_stat_call';
const String videoCallNotificationIcon = '@drawable/ic_stat_video_call';

String callNotificationIcon(CallMediaType mediaType) =>
    mediaType.isVideo ? videoCallNotificationIcon : voiceCallNotificationIcon;
