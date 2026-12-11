import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../call_manager.dart';
import '../core/theme/chatme_colors.dart';
import '../relay_manager.dart';
import '../widgets/user_avatar.dart';
import 'call_keep_awake.dart';
import 'call_pip.dart';

/// App-wide host for the video drawn over the activity while Android shows
/// system PiP.
///
/// The call screen route is a normal route, so Back simply pops it and the call
/// keeps running in the background notification. The host only draws video
/// inside Android's system PiP window, and expands back into the call screen
/// when that window is opened again.
class CallPipHost extends StatefulWidget {
  static const Key systemPipKey = ValueKey('system-call-pip');

  final CallManager manager;
  final RelayManager relayManager;
  final ValueListenable<bool> inPictureInPicture;
  final ValueListenable<int> openScreens;
  final Future<void> Function(bool enabled) setAutoEnter;
  final Future<void> Function() exitPip;
  final VoidCallback onOpenCall;
  final Future<void> Function(CallManager manager) syncPipWindow;
  final Future<void> Function() closePipWindow;
  final Widget child;

  const CallPipHost({
    super.key,
    required this.manager,
    required this.relayManager,
    required this.inPictureInPicture,
    required this.openScreens,
    required this.setAutoEnter,
    required this.exitPip,
    required this.onOpenCall,
    this.syncPipWindow = CallPipWindow.sync,
    this.closePipWindow = CallPipWindow.close,
    required this.child,
  });

  @override
  State<CallPipHost> createState() => _CallPipHostState();
}

class _CallPipHostState extends State<CallPipHost> {
  bool _autoEnter = false;
  bool _awake = false;
  bool _lastLive = false;
  bool _lastInPip = false;
  bool _lastCallScreenOpen = false;

  bool get _live => isVideoCallPipLive(
        state: widget.manager.callStateNotifier.value,
        isVideoCall: widget.manager.isVideoCall,
        callEnded: false,
        hasError: false,
      );

  @override
  void initState() {
    super.initState();
    _lastInPip = widget.inPictureInPicture.value;
    _addListeners();
    _sync(rebuild: false);
  }

  @override
  void didUpdateWidget(covariant CallPipHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager ||
        oldWidget.inPictureInPicture != widget.inPictureInPicture ||
        oldWidget.openScreens != widget.openScreens) {
      _removeListeners(oldWidget);
      _addListeners();
      _sync();
    }
  }

  @override
  void dispose() {
    _removeListeners(widget);
    if (_awake) CallKeepAwake.release();
    if (_autoEnter) widget.setAutoEnter(false);
    super.dispose();
  }

  void _addListeners() {
    widget.manager.callStateNotifier.addListener(_sync);
    widget.manager.remoteCameraOnNotifier.addListener(_refresh);
    widget.manager.remoteVideoRevisionNotifier.addListener(_refresh);
    widget.inPictureInPicture.addListener(_sync);
    widget.openScreens.addListener(_sync);
  }

  void _removeListeners(CallPipHost host) {
    host.manager.callStateNotifier.removeListener(_sync);
    host.manager.remoteCameraOnNotifier.removeListener(_refresh);
    host.manager.remoteVideoRevisionNotifier.removeListener(_refresh);
    host.inPictureInPicture.removeListener(_sync);
    host.openScreens.removeListener(_sync);
  }

  void _refresh() {
    if (_live) widget.syncPipWindow(widget.manager);
    if (mounted) setState(() {});
  }

  void _sync({bool rebuild = true}) {
    final live = _live;
    final wasLive = _lastLive;
    _lastLive = live;

    final inPip = widget.inPictureInPicture.value;
    final leftPip = _lastInPip && !inPip;
    _lastInPip = inPip;

    if (live != _autoEnter) {
      _autoEnter = live;
      widget.setAutoEnter(live);
    }

    if (live && !_awake) {
      _awake = true;
      CallKeepAwake.hold();
    } else if (!live && _awake) {
      _awake = false;
      CallKeepAwake.release();
    }

    if (wasLive && !live && inPip) {
      widget.exitPip();
    }

    final screenOpen = widget.openScreens.value > 0;
    final screenJustOpened = screenOpen && !_lastCallScreenOpen;
    _lastCallScreenOpen = screenOpen;
    if ((wasLive && !live) || screenJustOpened) {
      widget.closePipWindow();
    }

    if (leftPip && live && widget.openScreens.value == 0) {
      _reopenCallAfterPip();
    }

    // A call screen reports itself from initState/dispose, i.e. while the
    // route tree is building. Rebuilding the host in the same frame would be
    // called during build, so wait for the end of that frame.
    if (rebuild && mounted) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      } else {
        setState(() {});
      }
    }
  }

  /// Expanding Android's PiP window resumes the app. If the call is still
  /// live but its screen was popped earlier, bring it back to the foreground.
  void _reopenCallAfterPip() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.inPictureInPicture.value) return;
      if (widget.openScreens.value > 0) return;
      if (!_live) return;
      widget.onOpenCall();
    });
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    final state = manager.callStateNotifier.value;
    final open = widget.openScreens.value > 0;
    final isVideoCall = manager.isVideoCall;

    final showSystem = shouldShowSystemPipVideo(
      inPictureInPicture: widget.inPictureInPicture.value,
      state: state,
      isVideoCall: isVideoCall,
      callEnded: false,
      hasError: false,
      callScreenOpen: open,
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showSystem)
          Positioned.fill(
            child: ColoredBox(
              key: CallPipHost.systemPipKey,
              color: ChatmeColors.backgroundPrimary,
              child: _PipVideo(
                manager: manager,
                relayManager: widget.relayManager,
              ),
            ),
          ),
      ],
    );
  }
}

/// The remote camera, or the peer avatar while the camera is off.
class _PipVideo extends StatelessWidget {
  final CallManager manager;
  final RelayManager relayManager;

  const _PipVideo({required this.manager, required this.relayManager});

  @override
  Widget build(BuildContext context) {
    final renderer = manager.remoteRenderer;
    final hasRemote = manager.isRemoteCameraOn &&
        renderer != null &&
        renderer.srcObject != null;

    if (hasRemote) {
      return rtc.RTCVideoView(
        renderer,
        objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
      );
    }

    final name = manager.activePeerName ?? 'Unknown';
    return Container(
      color: ChatmeColors.surfaceRaised,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UserAvatar(
            pubkey: manager.activePeerPubkey ?? '',
            name: name,
            radius: 24,
            relayManager: relayManager,
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ChatmeColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
