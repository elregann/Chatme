import 'call_media_type.dart';

/// Notification copy for the three call surfaces that name the media type.
///
/// The voice strings are intentionally unchanged from the existing app, so a
/// voice call reads exactly as it did before video support.
String incomingCallNotificationText(CallMediaType mediaType) =>
    mediaType.isVideo ? 'Incoming video call' : 'Incoming voice call';

String missedCallNotificationText(CallMediaType mediaType) =>
    mediaType.isVideo ? 'Missed Video Call' : 'Missed Call';

String ongoingCallNotificationText(CallMediaType mediaType) =>
    mediaType.isVideo ? 'Ongoing video call' : 'Ongoing voice call';
