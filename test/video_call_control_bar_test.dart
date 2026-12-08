import 'package:chatme/calls/video_call_control_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const peerKeys = [
    VideoCallControlBar.cameraKey,
    VideoCallControlBar.muteKey,
    VideoCallControlBar.speakerKey,
    VideoCallControlBar.switchKey,
    VideoCallControlBar.hangupKey,
  ];

  Widget host({
    double width = 390,
    bool showAccept = false,
    bool isCameraOn = true,
    bool isMuted = false,
    bool isSpeakerOn = true,
    VoidCallback? onCamera,
    VoidCallback? onMute,
    VoidCallback? onSpeaker,
    VoidCallback? onSwitchCamera,
    VoidCallback? onAccept,
    VoidCallback? onHangup,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: VideoCallControlBar(
              showAccept: showAccept,
              isCameraOn: isCameraOn,
              isMuted: isMuted,
              isSpeakerOn: isSpeakerOn,
              onCamera: onCamera ?? () {},
              onMute: onMute ?? () {},
              onSpeaker: onSpeaker ?? () {},
              onSwitchCamera: onSwitchCamera ?? () {},
              onAccept: onAccept ?? () {},
              onHangup: onHangup ?? () {},
            ),
          ),
        ),
      ),
    );
  }

  Rect rectOf(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

  testWidgets('answered call shows all five controls', (tester) async {
    await tester.pumpWidget(host());

    for (final key in peerKeys) {
      expect(find.byKey(key), findsOneWidget);
    }
    expect(find.byKey(VideoCallControlBar.acceptKey), findsNothing);
  });

  testWidgets('incoming before answer offers accept instead of switch',
      (tester) async {
    await tester.pumpWidget(host(showAccept: true));

    expect(find.byKey(VideoCallControlBar.acceptKey), findsOneWidget);
    expect(find.byKey(VideoCallControlBar.switchKey), findsNothing);
    expect(find.byKey(VideoCallControlBar.hangupKey), findsOneWidget);
  });

  testWidgets('five buttons fit on a narrow phone without overflowing',
      (tester) async {
    await tester.pumpWidget(host(width: 320));

    expect(tester.takeException(), isNull);

    final capsule = rectOf(tester, VideoCallControlBar.capsuleKey);
    expect(capsule.width, lessThanOrEqualTo(320));

    final buttons = [
      VideoCallControlBar.cameraKey,
      VideoCallControlBar.muteKey,
      VideoCallControlBar.speakerKey,
      VideoCallControlBar.switchKey,
      VideoCallControlBar.hangupKey,
    ].map((key) => rectOf(tester, key)).toList();

    for (var i = 1; i < buttons.length; i++) {
      expect(buttons[i].left, greaterThan(buttons[i - 1].right));
    }
    for (final button in buttons) {
      expect(button.width, greaterThanOrEqualTo(40));
      expect(button.width, lessThanOrEqualTo(56));
    }
  });

  testWidgets('buttons keep a usable size on a wide screen', (tester) async {
    await tester.pumpWidget(host(width: 800));

    final mute = rectOf(tester, VideoCallControlBar.muteKey);
    expect(mute.width, closeTo(56, 0.01));
  });

  testWidgets('camera icon follows the camera state', (tester) async {
    await tester.pumpWidget(host(isCameraOn: true));
    expect(find.byIcon(Icons.videocam), findsOneWidget);

    await tester.pumpWidget(host(isCameraOn: false));
    expect(find.byIcon(Icons.videocam_off), findsOneWidget);
  });

  testWidgets('every tap reaches its callback', (tester) async {
    var camera = 0;
    var mute = 0;
    var speaker = 0;
    var switchCamera = 0;
    var hangup = 0;

    await tester.pumpWidget(
      host(
        onCamera: () => camera++,
        onMute: () => mute++,
        onSpeaker: () => speaker++,
        onSwitchCamera: () => switchCamera++,
        onHangup: () => hangup++,
      ),
    );

    await tester.tap(find.byKey(VideoCallControlBar.cameraKey));
    await tester.tap(find.byKey(VideoCallControlBar.muteKey));
    await tester.tap(find.byKey(VideoCallControlBar.speakerKey));
    await tester.tap(find.byKey(VideoCallControlBar.switchKey));
    await tester.tap(find.byKey(VideoCallControlBar.hangupKey));

    expect(camera, 1);
    expect(mute, 1);
    expect(speaker, 1);
    expect(switchCamera, 1);
    expect(hangup, 1);
  });
}
