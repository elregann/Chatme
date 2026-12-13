import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_notification_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voice notification text stays exactly as it is today', () {
    expect(incomingCallNotificationText(CallMediaType.voice),
        'Incoming voice call');
    expect(missedCallNotificationText(CallMediaType.voice), 'Missed Call');
    expect(ongoingCallNotificationText(CallMediaType.voice),
        'Ongoing voice call');
  });

  test('video notification text names the media type', () {
    expect(incomingCallNotificationText(CallMediaType.video),
        'Incoming video call');
    expect(missedCallNotificationText(CallMediaType.video), 'Missed Video Call');
    expect(ongoingCallNotificationText(CallMediaType.video),
        'Ongoing video call');
  });
}
