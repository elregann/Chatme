import 'package:chatme/call_manager.dart';
import 'package:chatme/calls/call_keep_awake.dart';
import 'package:chatme/calls/call_media_type.dart';
import 'package:chatme/calls/call_pip_host.dart';
import 'package:chatme/relay_manager.dart';
import 'package:chatme/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final manager = CallManager.instance;
  final relay = RelayManager();

  late ValueNotifier<bool> inPip;
  late ValueNotifier<int> openScreens;
  late List<bool> autoEnterCalls;
  late int openCalls;
  late int exitPipCalls;

  setUpAll(() {
    // An empty entry in the avatar memory cache renders the initials fallback
    // immediately, so the test never reaches Hive or the network.
    UserAvatar.precacheProvider('peer1', '');
  });

  setUp(() {
    manager.callStateNotifier.value = CallState.idle;
    manager.setSessionMediaType(CallMediaType.voice);
    manager.activePeerName = null;
    manager.activePeerPubkey = null;
    manager.activePeerColor = null;
    inPip = ValueNotifier<bool>(false);
    openScreens = ValueNotifier<int>(0);
    autoEnterCalls = [];
    openCalls = 0;
    exitPipCalls = 0;
    CallKeepAwake.reset();
    CallKeepAwake.toggle = (enable) async {};
  });

  tearDown(() {
    manager.callStateNotifier.value = CallState.idle;
    manager.setSessionMediaType(CallMediaType.voice);
    manager.activePeerName = null;
    manager.activePeerPubkey = null;
    manager.activePeerColor = null;
    CallKeepAwake.reset();
  });

  void startVideoCall({CallState state = CallState.active}) {
    manager.activePeerName = 'Alice';
    manager.activePeerPubkey = 'peer1';
    manager.activePeerColor = Colors.blue;
    manager.setSessionMediaType(CallMediaType.video);
    manager.callStateNotifier.value = state;
  }

  Widget host() {
    return MaterialApp(
      home: CallPipHost(
        manager: manager,
        inPictureInPicture: inPip,
        openScreens: openScreens,
        setAutoEnter: (enabled) async => autoEnterCalls.add(enabled),
        exitPip: () async => exitPipCalls++,
        onOpenCall: () => openCalls++,
        relayManager: relay,
        child: const Scaffold(body: Text('page')),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
      'turns automatic system PiP on for a live video call and off after',
      (tester) async {
    await tester.pumpWidget(host());
    await settle(tester);
    expect(autoEnterCalls, isEmpty);

    startVideoCall();
    await settle(tester);
    expect(autoEnterCalls, [true]);

    manager.callStateNotifier.value = CallState.idle;
    await settle(tester);
    expect(autoEnterCalls, [true, false]);
  });

  testWidgets('draws no floating video inside the app', (tester) async {
    startVideoCall();
    await tester.pumpWidget(host());
    await settle(tester);

    expect(find.text('page'), findsOneWidget);
    expect(find.byKey(const ValueKey('in-app-call-pip')), findsNothing);
    expect(find.byKey(CallPipHost.systemPipKey), findsNothing);
  });

  testWidgets('hands the window over to the system PiP video overlay',
      (tester) async {
    startVideoCall();
    inPip.value = true;
    await tester.pumpWidget(host());
    await settle(tester);

    expect(find.byKey(const ValueKey('in-app-call-pip')), findsNothing);
    expect(find.byKey(CallPipHost.systemPipKey), findsOneWidget);

    inPip.value = false;
    await settle(tester);
    expect(find.byKey(const ValueKey('in-app-call-pip')), findsNothing);
    expect(find.byKey(CallPipHost.systemPipKey), findsNothing);
  });

  testWidgets('expanding system PiP reopens the call screen', (tester) async {
    startVideoCall();
    inPip.value = true;
    await tester.pumpWidget(host());
    await settle(tester);

    inPip.value = false;
    await settle(tester);

    expect(openCalls, 1);
  });

  testWidgets('expanding system PiP keeps an already open call screen',
      (tester) async {
    startVideoCall();
    inPip.value = true;
    openScreens.value = 1;
    await tester.pumpWidget(host());
    await settle(tester);

    inPip.value = false;
    await settle(tester);

    expect(openCalls, 0);
  });

  testWidgets('shows no PiP for a voice call', (tester) async {
    manager.callStateNotifier.value = CallState.active;
    inPip.value = true;
    await tester.pumpWidget(host());
    await settle(tester);

    expect(find.byKey(const ValueKey('in-app-call-pip')), findsNothing);
    expect(find.byKey(CallPipHost.systemPipKey), findsNothing);
  });

  testWidgets('leaves system PiP when the call ends inside it', (tester) async {
    startVideoCall();
    inPip.value = true;
    await tester.pumpWidget(host());
    await settle(tester);

    manager.callStateNotifier.value = CallState.idle;
    await settle(tester);

    expect(exitPipCalls, 1);
  });

  testWidgets('keeps the screen awake for a live video call', (tester) async {
    final wake = <bool>[];
    CallKeepAwake.toggle = (enable) async => wake.add(enable);

    startVideoCall();
    await tester.pumpWidget(host());
    await settle(tester);
    expect(wake, [true]);

    manager.callStateNotifier.value = CallState.idle;
    await settle(tester);
    expect(wake, [true, false]);
  });
}
