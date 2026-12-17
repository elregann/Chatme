import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../call_manager.dart';
import 'call_media_type.dart';
import '../core/theme/chatme_colors.dart';
import '../core/utils/call_status_text.dart';
import '../core/utils/duration_utils.dart';
import '../widgets/user_avatar.dart';
import 'call_keep_awake.dart';
import 'pip_corner.dart';
import 'video_call_control_bar.dart';

/// Full-screen UI for a 1:1 video call.
///
/// Voice calls keep using the old [CallScreen] layout. This widget owns only
/// the video-specific presentation: the remote video, the draggable self-view,
/// the tap-to-hide chrome and the five-button capsule.
class VideoCallView extends StatefulWidget {
  static const Key viewKey = ValueKey('video-call-view');
  static const Key pipKey = ValueKey('video-call-pip');
  static const Key cameraOffTileKey = ValueKey('video-call-camera-off');
  static const Key incomingAvatarKey = ValueKey('video-call-incoming-avatar');
  static const Key localPreviewKey = ValueKey('video-call-local-preview');
  static const Key remoteVideoKey = ValueKey('video-call-remote-video');

  final String peerName;
  final String peerPubkey;
  final Color peerColor;
  final bool isIncoming;
  final dynamic relay;
  final CallState callState;
  final bool isAcceptedByMe;
  final bool hasError;
  final String? errorMessage;
  final bool callEnded;
  /// Shows only the remote video, for Android's small system PiP window.
  final bool compact;
  /// Fades the call controls in on the first frame. Used when returning from
  /// the native PiP window so the handoff feels continuous, not like a page
  /// swap. The video itself is never hidden.
  final bool animateEntry;
  final bool isMuted;
  final bool isSpeakerOn;
  final bool isCameraOn;
  final bool isRemoteCameraOn;
  final bool isFrontCamera;
  final rtc.RTCVideoRenderer? localRenderer;
  final rtc.RTCVideoRenderer? remoteRenderer;
  final VoidCallback onAccept;
  final VoidCallback onEnd;
  final VoidCallback onMinimize;
  final VoidCallback onCamera;
  final VoidCallback onMute;
  final VoidCallback onSpeaker;
  final VoidCallback onSwitchCamera;

  const VideoCallView({
    super.key,
    required this.peerName,
    required this.peerPubkey,
    required this.peerColor,
    required this.isIncoming,
    required this.relay,
    required this.callState,
    required this.isAcceptedByMe,
    required this.hasError,
    required this.errorMessage,
    required this.callEnded,
    this.compact = false,
    this.animateEntry = false,
    required this.isMuted,
    required this.isSpeakerOn,
    required this.isCameraOn,
    required this.isRemoteCameraOn,
    this.isFrontCamera = true,
    required this.localRenderer,
    required this.remoteRenderer,
    required this.onAccept,
    required this.onEnd,
    required this.onMinimize,
    required this.onCamera,
    required this.onMute,
    required this.onSpeaker,
    required this.onSwitchCamera,
  });

  @override
  State<VideoCallView> createState() => _VideoCallViewState();
}

class _VideoCallViewState extends State<VideoCallView> {
  static const Duration _chromeFadeDuration = Duration(milliseconds: 220);
  static const Duration _entryFadeDuration = Duration(milliseconds: 450);

  bool _chromeVisible = true;
  // Entry chrome starts hidden so it can fade in; the video is always shown.
  double _chromeOpacity = 1;
  Duration _chromeFade = _chromeFadeDuration;
  bool _swapped = false;
  PipCorner _pipCorner = PipCorner.topRight;
  Offset? _pipDragOrigin;
  Timer? _hideTimer;
  Timer? _durationTimer;

  bool get _answered =>
      widget.callState == CallState.active ||
      widget.callState == CallState.connecting ||
      widget.callState == CallState.reconnecting ||
      widget.isAcceptedByMe;

  bool get _inCallChromeHidden => !_chromeVisible && _answered;

  @override
  void initState() {
    super.initState();
    CallKeepAwake.hold();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.callState == CallState.active) setState(() {});
    });
    if (widget.animateEntry && !widget.compact) {
      // Video is already on screen (native PiP expand). Keep controls invisible
      // for the first frame, then fade them in so the handoff reads as one
      // continuous moment, not a page swap.
      _chromeOpacity = 0;
      _chromeFade = _entryFadeDuration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _chromeOpacity = 1);
      });
    }
    if (_answered) _scheduleHide();
  }

  @override
  void didUpdateWidget(covariant VideoCallView oldWidget) {
    super.didUpdateWidget(oldWidget);

    final wasActive = oldWidget.callState == CallState.active;
    final isActive = widget.callState == CallState.active;
    if (!wasActive && isActive) {
      _chromeVisible = true;
      _scheduleHide();
    }
    if (!_answered) {
      _hideTimer?.cancel();
      _chromeVisible = true;
    }
    if (oldWidget.callState != CallState.idle &&
        widget.callState == CallState.idle) {
      _hideTimer?.cancel();
      _chromeVisible = true;
    }
    // Keep the "Call ended" label visible while the route animates out, even
    // if the user had already hidden the chrome.
    if (widget.callState == CallState.ending) {
      _hideTimer?.cancel();
      _chromeVisible = true;
    }
  }

  @override
  void dispose() {
    CallKeepAwake.release();
    _hideTimer?.cancel();
    _durationTimer?.cancel();
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_answered) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_answered) return;
      setState(() => _chromeVisible = false);
    });
  }

  void _toggleChrome() {
    // Before answering, the status and the accept button must stay visible.
    if (!_answered) return;
    setState(() => _chromeVisible = !_chromeVisible);
    if (_chromeVisible) {
      _scheduleHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  void _swapViews() {
    if (!_answered) return;
    setState(() => _swapped = !_swapped);
    _scheduleHide();
  }

  PipBounds _pipBounds(Size area) => PipBounds(
        area: area,
        pip: _pipSize(),
        margin: 12,
        top: MediaQuery.paddingOf(context).top + 92,
        bottom: 96,
      );

  void _pipDragStart(PipBounds bounds) {
    _pipDragOrigin = pipCornerOrigin(_pipCorner, bounds);
  }

  void _pipDragUpdate(Offset delta, PipBounds bounds) {
    final origin = _pipDragOrigin ?? pipCornerOrigin(_pipCorner, bounds);
    setState(() => _pipDragOrigin = clampPipOrigin(origin + delta, bounds));
  }

  void _pipDragEnd(PipBounds bounds) {
    final origin = _pipDragOrigin;
    if (origin == null) return;
    setState(() {
      _pipCorner = nearestPipCorner(origin, bounds);
      _pipDragOrigin = null;
    });
  }

  Size _pipSize() {
    final width = MediaQuery.sizeOf(context).width;
    final pipWidth = (width * 0.225).clamp(78.0, 96.0);
    final pipHeight = (pipWidth * 16 / 9).clamp(138.0, 170.0);
    return Size(pipWidth, pipHeight);
  }

  String _statusText() {
    if (widget.hasError) return widget.errorMessage ?? 'Error';
    if (widget.callEnded) return 'Call ended';
    if (widget.callState == CallState.active) {
      return DurationUtils.formatClock(CallManager.instance.currentDuration);
    }
    final direction = widget.isIncoming ? CallType.incoming : CallType.outgoing;
    return callStatusText(
          state: widget.callState,
          direction: direction,
          mediaType: CallMediaType.video,
        ) ??
        (widget.isIncoming
            ? incomingCallLabel(CallMediaType.video)
            : 'Calling');
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return Container(
        key: VideoCallView.viewKey,
        color: ChatmeColors.backgroundPrimary,
        child: _remoteSide(isMain: true),
      );
    }

    return Container(
      key: VideoCallView.viewKey,
      color: ChatmeColors.backgroundPrimary,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final main = _buildMain();
          final showPip = _answered;
          final pipSize = _pipSize();
          final pipBounds = _pipBounds(
            Size(constraints.maxWidth, constraints.maxHeight),
          );
          final pipOrigin =
              _pipDragOrigin ?? pipCornerOrigin(_pipCorner, pipBounds);

          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleChrome,
                  child: main,
                ),
              ),
              if (showPip)
                AnimatedPositioned(
                  duration: _pipDragOrigin == null
                      ? const Duration(milliseconds: 220)
                      : Duration.zero,
                  curve: Curves.easeOutCubic,
                  left: pipOrigin.dx,
                  top: pipOrigin.dy,
                  child: IgnorePointer(
                    ignoring: _chromeOpacity == 0,
                    child: AnimatedOpacity(
                      opacity: _chromeOpacity,
                      duration: _chromeFade,
                      child: GestureDetector(
                        key: VideoCallView.pipKey,
                        onTap: _swapViews,
                        onPanStart: (_) => _pipDragStart(pipBounds),
                        onPanUpdate: (details) =>
                            _pipDragUpdate(details.delta, pipBounds),
                        onPanEnd: (_) => _pipDragEnd(pipBounds),
                        onPanCancel: () => _pipDragEnd(pipBounds),
                        child: _buildPip(pipSize),
                      ),
                    ),
                  ),
                ),
              _buildTopChrome(),
              _buildBottomChrome(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMain() {
    if (!_answered) {
      if (widget.isIncoming) {
        return _incomingAvatar();
      }
      return _localSide(isMain: true);
    }
    return _swapped ? _localSide(isMain: true) : _remoteSide(isMain: true);
  }

  Widget _buildPip(Size size) {
    final child =
        _swapped ? _remoteSide(isMain: false) : _localSide(isMain: false);

    return Container(
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(90),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ColoredBox(
          color: ChatmeColors.surfaceBase,
          child: child,
        ),
      ),
    );
  }

  Widget _incomingAvatar() {
    return Container(
      key: VideoCallView.incomingAvatarKey,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [ChatmeColors.surfaceBase, ChatmeColors.backgroundPrimary],
        ),
      ),
      alignment: Alignment.center,
      child: UserAvatar(
        pubkey: widget.peerPubkey,
        name: widget.peerName,
        radius: 60,
        relayManager: widget.relay,
      ),
    );
  }

  Widget _localSide({required bool isMain}) {
    final renderer = widget.localRenderer;
    if (widget.isCameraOn && renderer != null) {
      return SizedBox.expand(
        key: isMain ? VideoCallView.localPreviewKey : null,
        child: rtc.RTCVideoView(
          renderer,
          mirror: widget.isFrontCamera,
          objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        ),
      );
    }

    return _cameraOffTile(isMain: isMain);
  }

  Widget _remoteSide({required bool isMain}) {
    if (!widget.isRemoteCameraOn) {
      return _cameraOffTile(isMain: isMain);
    }

    final renderer = widget.remoteRenderer;
    if (renderer == null || renderer.srcObject == null) {
      return _placeholderTile(isMain: isMain);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        rtc.RTCVideoView(
          renderer,
          objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          key: isMain ? VideoCallView.remoteVideoKey : null,
        ),
        if (widget.callState != CallState.active && !renderer.value.renderVideo)
          _placeholderTile(isMain: isMain),
      ],
    );
  }

  Widget _cameraOffTile({required bool isMain}) {
    return Container(
      key: isMain ? VideoCallView.cameraOffTileKey : null,
      color: ChatmeColors.surfaceBase,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.videocam_off,
            size: isMain ? 44 : 22,
            color: ChatmeColors.textMuted,
          ),
          if (isMain) ...[
            const SizedBox(height: 14),
            const Text(
              'Camera off',
              style: TextStyle(
                color: ChatmeColors.textSecondary,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _placeholderTile({required bool isMain}) {
    return Container(
      color: ChatmeColors.backgroundPrimary.withAlpha(isMain ? 150 : 180),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: ChatmeColors.textSecondary,
            ),
          ),
          if (isMain) ...[
            const SizedBox(height: 14),
            Text(
              _statusText(),
              style: const TextStyle(
                color: ChatmeColors.textSecondary,
                fontSize: 14,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _onChromeFadeEnd() {
    if (_chromeFade == _chromeFadeDuration || !mounted) return;
    setState(() => _chromeFade = _chromeFadeDuration);
  }

  Widget _buildTopChrome() {
    final status = _statusText();

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: _inCallChromeHidden || _chromeOpacity == 0,
        child: AnimatedOpacity(
          opacity: _inCallChromeHidden ? 0 : _chromeOpacity,
          duration: _chromeFade,
          onEnd: _onChromeFadeEnd,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withAlpha(170),
                  Colors.black.withAlpha(0),
                ],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 48,
                      child: IconButton(
                        icon: const Icon(
                            Icons.close_fullscreen_rounded,
                            size: 35),
                        color: ChatmeColors.textSecondary,
                        onPressed: widget.onMinimize,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              widget.peerName,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ChatmeColors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              status,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: widget.hasError
                                    ? ChatmeColors.statusDanger
                                    : ChatmeColors.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomChrome() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: _inCallChromeHidden || _chromeOpacity == 0,
        child: AnimatedOpacity(
          opacity: _inCallChromeHidden ? 0 : _chromeOpacity,
          duration: _chromeFade,
          child: Container(
            padding: EdgeInsets.only(
              top: 40,
              bottom: MediaQuery.paddingOf(context).bottom + 22,
            ),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withAlpha(0),
                  Colors.black.withAlpha(180),
                ],
              ),
            ),
            child: Center(
              child: VideoCallControlBar(
                showAccept: widget.isIncoming && !_answered,
                isCameraOn: widget.isCameraOn,
                isMuted: widget.isMuted,
                isSpeakerOn: widget.isSpeakerOn,
                onCamera: () {
                  widget.onCamera();
                  _scheduleHide();
                },
                onMute: () {
                  widget.onMute();
                  _scheduleHide();
                },
                onSpeaker: () {
                  widget.onSpeaker();
                  _scheduleHide();
                },
                onSwitchCamera: () {
                  widget.onSwitchCamera();
                  _scheduleHide();
                },
                onAccept: widget.onAccept,
                onHangup: widget.onEnd,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
