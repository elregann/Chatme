import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_keep_awake.dart';
import 'package:chatme/calls/video_call_control_bar.dart';
import 'package:chatme/calls/video_call_view.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    // An empty entry in the avatar memory cache renders the initials fallback
    // immediately, so the test never reaches Hive or the network.
    UserAvatar.precacheProvider('peer1', '');
  });

  Widget host({
    bool isIncoming = false,
    CallState callState = CallState.idle,
    bool isAcceptedByMe = false,
    bool isCameraOn = true,
    bool isRemoteCameraOn = true,
    bool isMuted = false,
    bool isSpeakerOn = true,
    bool callEnded = false,
    bool compact = false,
    bool animateEntry = false,
    String? errorMessage,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: VideoCallView(
          peerName: 'Alice',
          peerPubkey: 'peer1',
          peerColor: Colors.blue,
          isIncoming: isIncoming,
          relay: RelayManager(),
          callState: callState,
          isAcceptedByMe: isAcceptedByMe,
          hasError: errorMessage != null,
          errorMessage: errorMessage,
          callEnded: callEnded,
          compact: compact,
          animateEntry: animateEntry,
          isMuted: isMuted,
          isSpeakerOn: isSpeakerOn,
          isCameraOn: isCameraOn,
          isRemoteCameraOn: isRemoteCameraOn,
          localRenderer: null,
          remoteRenderer: null,
          onAccept: () {},
          onEnd: () {},
          onMinimize: () {},
          onCamera: () {},
          onMute: () {},
          onSpeaker: () {},
          onSwitchCamera: () {},
        ),
      ),
    );
  }

  testWidgets('the screen stays awake while the video view is on screen',
      (tester) async {
    CallKeepAwake.reset();
    final calls = <bool>[];
    CallKeepAwake.toggle = (enable) async => calls.add(enable);
    addTearDown(CallKeepAwake.reset);

    await tester.pumpWidget(
      host(callState: CallState.active, isAcceptedByMe: true),
    );
    expect(calls, [true]);

    await tester.pumpWidget(const SizedBox());
    expect(calls, [true, false]);
  });

  testWidgets('an incoming call shows the avatar until it is answered',
      (tester) async {
    await tester.pumpWidget(
      host(isIncoming: true, callState: CallState.initializing),
    );

    expect(find.byKey(VideoCallView.incomingAvatarKey), findsOneWidget);
    expect(find.byKey(VideoCallView.pipKey), findsNothing);
    expect(find.byKey(VideoCallControlBar.capsuleKey), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an outgoing call previews the local camera before answer',
      (tester) async {
    await tester.pumpWidget(host(callState: CallState.initializing));

    expect(find.byKey(VideoCallView.incomingAvatarKey), findsNothing);
    expect(find.byKey(VideoCallView.pipKey), findsNothing);
    expect(find.text('Calling'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an answered call shows the self-view as a floating tile',
      (tester) async {
    await tester.pumpWidget(
      host(callState: CallState.active, isAcceptedByMe: true),
    );
    await tester.pump();

    expect(find.byKey(VideoCallView.pipKey), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  group('self-view tile position', () {
    Future<void> pumpAnswered(WidgetTester tester) async {
      await tester.pumpWidget(
        host(callState: CallState.active, isAcceptedByMe: true),
      );
      await tester.pump();
    }

    Offset tileOrigin(WidgetTester tester) =>
        tester.getTopLeft(find.byKey(VideoCallView.pipKey));

    testWidgets('starts in the top right corner', (tester) async {
      await pumpAnswered(tester);

      final origin = tileOrigin(tester);
      final size = tester.getSize(find.byKey(VideoCallView.pipKey));
      expect(origin.dx + size.width, 800 - 12);
      expect(origin.dy, 92);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dragged to the left it settles in the top left corner',
        (tester) async {
      await pumpAnswered(tester);

      await tester.drag(find.byKey(VideoCallView.pipKey), const Offset(-600, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tileOrigin(tester), const Offset(12, 92));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dragged down it settles in the bottom right corner',
        (tester) async {
      await pumpAnswered(tester);
      final size = tester.getSize(find.byKey(VideoCallView.pipKey));

      await tester.drag(find.byKey(VideoCallView.pipKey), const Offset(0, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final origin = tileOrigin(tester);
      expect(origin.dx + size.width, 800 - 12);
      expect(origin.dy, 600 - size.height - 96);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a short drag snaps back to the same corner', (tester) async {
      await pumpAnswered(tester);
      final before = tileOrigin(tester);

      await tester.drag(find.byKey(VideoCallView.pipKey), const Offset(-20, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tileOrigin(tester), before);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tap still swaps the pictures after a move', (tester) async {
      await tester.pumpWidget(
        host(
          callState: CallState.active,
          isAcceptedByMe: true,
          isCameraOn: false,
        ),
      );
      await tester.pump();

      await tester.drag(find.byKey(VideoCallView.pipKey), const Offset(-600, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(VideoCallView.pipKey));
      await tester.pump();

      expect(find.text('Camera off'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a peer with the camera off shows the dark placeholder tile',
      (tester) async {
    await tester.pumpWidget(
      host(
        callState: CallState.active,
        isAcceptedByMe: true,
        isRemoteCameraOn: false,
      ),
    );
    await tester.pump();

    expect(find.byKey(VideoCallView.cameraOffTileKey), findsOneWidget);
    expect(find.text('Camera off'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('swapping to the local side shows camera off as a label',
      (tester) async {
    await tester.pumpWidget(
      host(
        callState: CallState.active,
        isAcceptedByMe: true,
        isCameraOn: false,
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(VideoCallView.pipKey));
    await tester.pump();

    expect(find.text('Camera off'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unanswered call never hides its accept controls',
      (tester) async {
    await tester.pumpWidget(
      host(isIncoming: true, callState: CallState.initializing),
    );

    await tester.tapAt(const Offset(120, 300));
    await tester.pump(const Duration(milliseconds: 250));

    final chrome = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(VideoCallControlBar.capsuleKey),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(chrome.ignoring, isFalse);
    expect(find.byKey(VideoCallControlBar.acceptKey), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chrome hides itself during a call and comes back on tap',
      (tester) async {
    await tester.pumpWidget(
      host(callState: CallState.active, isAcceptedByMe: true),
    );
    await tester.pump();

    IgnorePointer chrome() => tester.widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(VideoCallControlBar.capsuleKey),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );

    expect(chrome().ignoring, isFalse);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 250));
    expect(chrome().ignoring, isTrue);

    await tester.tapAt(const Offset(120, 300));
    await tester.pump(const Duration(milliseconds: 250));
    expect(chrome().ignoring, isFalse);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact mode shows only the video for the system PiP window',
      (tester) async {
    await tester.pumpWidget(
      host(
        callState: CallState.active,
        isAcceptedByMe: true,
        isRemoteCameraOn: false,
        compact: true,
      ),
    );
    await tester.pump();

    expect(find.byKey(VideoCallView.viewKey), findsOneWidget);
    expect(find.byKey(VideoCallView.cameraOffTileKey), findsOneWidget);
    expect(find.byKey(VideoCallView.pipKey), findsNothing);
    expect(find.byKey(VideoCallControlBar.capsuleKey), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('entry animation fades chrome in without hiding the video',
      (tester) async {
    await tester.pumpWidget(
      host(
        callState: CallState.active,
        isAcceptedByMe: true,
        animateEntry: true,
      ),
    );
    // First frame: video is there, chrome starts faded out.
    final chromeFinder = find
        .ancestor(
          of: find.byKey(VideoCallControlBar.capsuleKey),
          matching: find.byType(IgnorePointer),
        )
        .first;
    IgnorePointer chrome() => tester.widget<IgnorePointer>(chromeFinder);
    final opacityFinder = find
        .ancestor(
          of: find.byKey(VideoCallControlBar.capsuleKey),
          matching: find.byType(AnimatedOpacity),
        )
        .first;
    AnimatedOpacity opacity() => tester.widget<AnimatedOpacity>(opacityFinder);

    expect(find.byKey(VideoCallView.viewKey), findsOneWidget);
    expect(opacity().opacity, 0);
    // Controls are not tappable while invisible.
    expect(chrome().ignoring, isTrue);

    // The self-view is part of the call UI, so it fades in with the chrome.
    final pipOpacityFinder = find
        .ancestor(
          of: find.byKey(VideoCallView.pipKey),
          matching: find.byType(AnimatedOpacity),
        )
        .first;
    AnimatedOpacity pipOpacity() =>
        tester.widget<AnimatedOpacity>(pipOpacityFinder);
    expect(pipOpacity().opacity, 0);

    // Kick the post-frame fade-in, then confirm it ends fully visible.
    await tester.pump(); // runs post-frame callback -> setState(opacity=1)
    await tester.pump(); // builds the frame that starts the animation
    await tester.pump(const Duration(milliseconds: 300));
    expect(opacity().opacity, 1);
    expect(chrome().ignoring, isFalse);
    expect(pipOpacity().opacity, 1);

    await tester.pumpWidget(const SizedBox());
  });
}
