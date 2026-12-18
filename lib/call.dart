// call.dart

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proximity_sensor/proximity_sensor.dart';
import 'call_manager.dart';
import 'calls/call_media_type.dart';
import 'calls/call_pip.dart';
import 'calls/call_proximity.dart';
import 'calls/call_signal_media.dart';
import 'calls/video_call_view.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/call_status_text.dart';
import 'core/utils/duration_utils.dart';
import 'widgets/call_control_bar.dart';
import 'widgets/user_avatar.dart';
import 'notification_handler.dart';

class CallScreen extends StatefulWidget {
  final String peerName;
  final String peerPubkey;
  final bool isIncoming;
  final dynamic relay;
  final Color peerColor;
  final String? remoteSdp;
  final bool autoAccept;
  final CallMediaType mediaType;
  /// Fades the video-call chrome in on first frame (used when returning from
  /// the native PiP window so the handoff feels continuous).
  final bool animateEntry;
  final VoidCallback onClose;

  const CallScreen({
    super.key,
    required this.peerName,
    required this.peerPubkey,
    required this.isIncoming,
    required this.relay,
    required this.peerColor,
    this.remoteSdp,
    this.autoAccept = false,
    this.mediaType = CallMediaType.voice,
    this.animateEntry = false,
    required this.onClose,
  }) : assert(
            peerPubkey != '',
            'CallScreen: peerPubkey must not be empty. '
            'Use CallScreenNavigator.showCallScreen or '
            'CallManager.startCallFlow.');

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final CallManager _callManager = CallManager.instance;

  bool _isAcceptedByMe = false;
  bool _hasError = false;
  String? _errorMessage;

  /// Latches "Call ended" while the route animates out, so a rapid
  /// `ending` -> `idle` teardown cannot flash "Calling" for a frame.
  bool _callEnded = false;

  Timer? _errorAutoCloseTimer;
  StreamSubscription<int>? _proximitySubscription;
  Future<void> _proximityChain = Future<void>.value();
  bool _proximityDisabled = false;
  bool _proximityClosed = false;

  final List<String> _callbackIds = [];
  bool _isInitializing = false;
  bool _isEndingCall = false;
  bool _closing = false;

  /// Captured while the route is still alive so [dispose] can restore the
  /// system UI with the right icon brightness without looking up inherited
  /// widgets after deactivation.
  Brightness _themeBrightness = Brightness.dark;

  bool get _isVideoSession =>
      widget.mediaType.isVideo || _callManager.isVideoCall;

  @override
  void initState() {
    super.initState();
    CallScreenNavigator.openScreensNotifier.value++;
    CallPipBridge.inPictureInPicture.addListener(_onPipModeChanged);
    _callEnded = trackCallEnded(
      ended: false,
      state: _callManager.callState,
    );
    _setupCallbacks();

    _logCallEvent('call_screen_init', {
      'isIncoming': widget.isIncoming,
      'peerName': widget.peerName,
      'hasRemoteSdp': widget.remoteSdp != null && widget.remoteSdp!.isNotEmpty
    });

    // Proximity screen off is a voice-call behaviour. A video call must keep the
    // screen on, otherwise putting the phone to your ear hides the video.
    if (!widget.mediaType.isVideo) {
      _syncProximity();
    } else {
      _callManager.remoteCameraOnNotifier.addListener(_onRemoteCameraChanged);
      _callManager.remoteVideoRevisionNotifier
          .addListener(_onRemoteCameraChanged);
    }

    if (_callManager.callState != CallState.idle) {
      debugPrint("Screen reopened: Skipping new call initialization.");
      // A brand-new outgoing call can be requested while the previous call is
      // still in its `ending` grace window. Wait for that teardown to finish
      // instead of leaving the user on a screen that never dials.
      if (!widget.isIncoming && _callManager.callState == CallState.ending) {
        _startOutgoingWhenIdle();
      }
    } else {
      if (!widget.isIncoming) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _startAfterTransition(_startOutgoingCall);
        });
      } else {
        _callManager.currentCallDirection = CallType.incoming;
        _callManager.setSessionInfo(
            widget.peerName, widget.peerPubkey, widget.peerColor);
        _callManager.setSessionMediaType(widget.mediaType);
        _startMissedCallTimeout();
        _callManager.incomingScreenAccept = _acceptIncomingCall;
        _callManager.incomingScreenDecline = _endCall;
        if (widget.autoAccept) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _acceptIncomingCall();
          });
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _themeBrightness = Theme.of(context).brightness;
  }

  @override
  void dispose() {
    _cancelAllTimers();
    _cleanupResources();
    CallPipBridge.inPictureInPicture.removeListener(_onPipModeChanged);
    CallScreenNavigator.openScreensNotifier.value--;
    super.dispose();
  }

  void _setupCallbacks() {
    _callbackIds.clear();
    _callbackIds.add(_callManager.addConnectionCallback(_onCallConnected));
    _callbackIds.add(_callManager.addErrorCallback(_onCallError));
    _callbackIds.add(_callManager.addCallEndedCallback(_onCallEnded));
    _callbackIds.add(_callManager.addStateChangeCallback(_onCallStateChanged));
  }

  bool get _wantsProximityScreenOff =>
      !_proximityClosed &&
      !_proximityDisabled &&
      shouldUseProximityScreenOff(
        isWeb: kIsWeb,
        isVideo: _isVideoSession,
        speakerOn: _callManager.isSpeakerOn,
      );

  void _syncProximity() {
    _proximityChain = _proximityChain.then((_) => _applyProximity());
  }

  Future<void> _applyProximity() async {
    final bool want = _wantsProximityScreenOff;
    if (want == (_proximitySubscription != null)) return;
    try {
      if (want) {
        await ProximitySensor.setProximityScreenOff(true);
        if (!_wantsProximityScreenOff) return;
        _proximitySubscription =
            ProximitySensor.events.listen((_) {}, onError: (Object _) {});
      } else {
        await _proximitySubscription?.cancel();
        _proximitySubscription = null;
        await ProximitySensor.setProximityScreenOff(false);
      }
    } catch (e) {
      debugPrint('Proximity sensor not available: $e');
    }
  }

  void _stopProximity() {
    _proximityClosed = true;
    final subscription = _proximitySubscription;
    _proximitySubscription = null;
    if (subscription == null) return;
    unawaited(subscription.cancel());
    unawaited(ProximitySensor.setProximityScreenOff(false).catchError((_) {}));
  }

  void _startMissedCallTimeout() {
    _cancelTimer(_errorAutoCloseTimer);
    _errorAutoCloseTimer = Timer(
        const Duration(seconds: CallConstants.connectionTimeoutSeconds + 10),
        _handleMissedCallTimeout);
  }

  void _handleMissedCallTimeout() {
    if (mounted &&
        !_isAcceptedByMe &&
        _callManager.callState != CallState.active &&
        !_hasError) {
      _logCallEvent('missed_call_timeout');
      setState(() {
        _hasError = true;
        _errorMessage = 'Call not answered';
      });
      _callManager.stopCall(sendHangupSignal: false);
      _scheduleAutoClose();
    }
  }

  void _scheduleAutoClose() {
    _cancelTimer(_errorAutoCloseTimer);
    _errorAutoCloseTimer =
        Timer(const Duration(seconds: CallConstants.errorAutoCloseSeconds), () {
      if (mounted && _hasError) {
        _endCall(isTimeout: true);
      }
    });
  }

  void _startAfterTransition(VoidCallback action) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) {
      action();
      return;
    }
    bool started = false;
    void run() {
      if (started || !mounted) return;
      started = true;
      action();
    }

    late AnimationStatusListener listener;
    listener = (status) {
      if (status == AnimationStatus.completed) {
        animation.removeStatusListener(listener);
        run();
      }
    };
    animation.addStatusListener(listener);
    Future.delayed(const Duration(milliseconds: 700), () {
      animation.removeStatusListener(listener);
      run();
    });
  }

  /// Waits for a previous call to finish its `ending` teardown, then starts
  /// this outgoing call. Without this, tapping call on a contact right after
  /// hanging up could open a call screen that never dials.
  Future<void> _startOutgoingWhenIdle() async {
    for (int i = 0; i < 50; i++) {
      if (!mounted || _callManager.callState != CallState.ending) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || _callManager.callState != CallState.idle) return;
    _startAfterTransition(_startOutgoingCall);
  }

  Future<void> _startOutgoingCall() async {
    if (_callManager.callState == CallState.active ||
        _callManager.callState == CallState.connecting) {
      _logCallEvent('already_in_call_skipping_offer');
      _onCallConnected();
      return;
    }

    if (_isInitializing ||
        _callManager.callState != CallState.idle ||
        _isEndingCall ||
        _hasError) {
      _logCallEvent('call_start_skipped', {
        'initializing': _isInitializing,
        'callState': _callManager.callState.toString(),
        'ending': _isEndingCall,
        'hasError': _hasError
      });
      return;
    }

    // Re-assert the session after any previous call finished its teardown:
    // CallManager clears activePeer* when it reaches `idle`.
    _callManager.currentCallDirection = CallType.outgoing;
    _callManager.setSessionInfo(
      widget.peerName,
      widget.peerPubkey,
      widget.peerColor,
    );
    _callManager.setSessionMediaType(widget.mediaType);

    setState(() {
      _isInitializing = true;
      _hasError = false;
      _errorMessage = null;
    });

    try {
      await _callManager.makeOffer(
        widget.peerPubkey,
        widget.relay,
        _onCallConnected,
      );
    } catch (e) {
      if (mounted && !_hasError) {
        _handleError('Failed to start call: ${e.toString()}');
      }
    } finally {
      if (mounted && _isInitializing) {
        setState(() => _isInitializing = false);
      }
    }
  }

  Future<void> _acceptIncomingCall() async {
    if (_isAcceptedByMe ||
        _isInitializing ||
        _callManager.callState != CallState.idle ||
        _isEndingCall) {
      return;
    }

    _cancelTimer(_errorAutoCloseTimer);
    NotificationHandler.cancelIncomingCall();

    setState(() {
      _isInitializing = true;
      _isAcceptedByMe = true;
      _hasError = false;
    });

    try {
      // Capture the SDP if it already exists
      String? sdp = widget.remoteSdp ?? _callManager.pendingIncoming?.remoteSdp;
      CallMediaType resolvedMediaType =
          _callManager.pendingIncoming?.mediaType ?? widget.mediaType;
      bool remoteCameraOn =
          _callManager.pendingIncoming?.remoteCameraOn ?? true;

      // If SDP is not ready (cold start), wait for the relay to populate it
      int retries = 0;
      while ((sdp == null || sdp.isEmpty) && retries < 150 && mounted) {
        await Future.delayed(const Duration(milliseconds: 100));
        final pending = _callManager.pendingIncoming;
        sdp = pending?.remoteSdp;
        if (pending != null) {
          resolvedMediaType = pending.mediaType;
          remoteCameraOn = pending.remoteCameraOn;
        }
        retries++;
      }

      // Now that we have the SDP (or timed out), clear the pending call
      _callManager.pendingIncoming = null;

      if (sdp == null || sdp.isEmpty) {
        throw Exception('Remote SDP not received in time');
      }

      if (resolvedMediaType.isVideo && !widget.mediaType.isVideo) {
        _proximityDisabled = true;
        _syncProximity();
        _callManager.remoteCameraOnNotifier.removeListener(_onRemoteCameraChanged);
        _callManager.remoteCameraOnNotifier.addListener(_onRemoteCameraChanged);
        _callManager.remoteVideoRevisionNotifier
            .removeListener(_onRemoteCameraChanged);
        _callManager.remoteVideoRevisionNotifier
            .addListener(_onRemoteCameraChanged);
      }

      await _callManager.handleOffer(
        sdp,
        widget.peerPubkey,
        widget.relay,
        _onCallConnected,
        mediaType: resolvedMediaType,
        remoteCameraOn: remoteCameraOn,
      );

      _logCallEvent('call_accepted_manually');
    } catch (e) {
      if (mounted && !_hasError) {
        _handleError('Failed to accept call');
      }
    } finally {
      if (mounted && _isInitializing) {
        setState(() => _isInitializing = false);
      }
    }
  }

  void _endCall({bool isTimeout = false}) {
    if (_isEndingCall || !mounted) return;

    // Stays true until the screen is disposed. Resetting it in a finally
    // block allowed a second hangup tap to start a parallel teardown.
    _isEndingCall = true;
    _logCallEvent('call_ending_started', {'isTimeout': isTimeout});

    // Declined or timed out from the screen: stop the ringing notification too.
    if (widget.isIncoming) {
      NotificationHandler.cancelIncomingCall();
      _callManager.pendingIncoming = null;
    }

    try {
      final shouldSignalPeer = CallManager.shouldSendCallCancelSignal(
        direction: _callManager.currentCallDirection,
        wasConnected: _callManager.wasCallConnected,
        outgoingOfferDispatched: _callManager.outgoingOfferDispatched,
      );
      final hangup = shouldSignalPeer
          ? userEndCallSignal(
              widget.mediaType,
              isTimeout: isTimeout,
            )
          : null;
      if (hangup != null && widget.relay != null) {
        // Carry the media type so a caller who gives up while the callee is
        // locked or offline still produces a "Missed Video Call" push.
        widget.relay.sendCallSignal(widget.peerPubkey, hangup);
      } else if (!shouldSignalPeer) {
        _logCallEvent('cancel_before_offer_dispatched_no_signal');
      }

      _cancelAllTimers();

      // The `byUser` flag tells CallManager that the user explicitly
      // tapped end. This changes the resulting label for incoming calls:
      // if the user did anything (accept or reject), the log shows
      // "Incoming Call"; only unanswered, un-actioned calls become
      // "Missed Call".
      //
      // Timeout-driven closes (isTimeout: true) are NOT user actions
      // and must remain "missed".
      //
      // stopCall emits `ending` synchronously; _onCallStateChanged starts the
      // pop animation there, while media teardown/Hive writes wait inside
      // stopCall's ~300 ms window. The screen therefore never blocks on the
      // teardown before dismissing.
      _callManager.stopCall(
        sendHangupSignal: false,
        byUser: !isTimeout,
      );

      if (isTimeout && mounted) setState(() => _hasError = true);

      // Fallback for the case where another stopCall is already in flight and
      // did not emit a state change for this screen.
      if (!isTimeout) _closeScreen();
    } catch (e) {
      _logCallEvent('call_ending_error', {'error': e.toString()});
    }
  }

  void _onCallConnected() {
    if (!mounted) return;

    setState(() {
      _hasError = false;
      _errorMessage = null;
    });
  }

  void _onCallError(String? error) {
    if (!mounted || _hasError || _isEndingCall) return;

    setState(() {
      _hasError = true;
      _errorMessage = error ?? 'An error occurred';
    });

    _scheduleAutoClose();
  }

  Future<void> _closeScreen() async {
    if (_closing) return;
    _closing = true;
    if (ModalRoute.of(context)?.isFirst != true) {
      Navigator.of(context).pop();
      return;
    }
    for (int i = 0; i < 50 && _callManager.callState != CallState.idle; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    await Future.delayed(const Duration(milliseconds: 700));
    SystemNavigator.pop();
  }

  void _openPipWindowIfLive() {
    if (_isEndingCall || _closing) return;
    unawaited(CallPipWindow.openIfLive(
      _callManager,
      callEnded: _callEnded,
      hasError: _hasError,
    ));
  }

  void _minimize() {
    if (ModalRoute.of(context)?.isFirst == true) {
      if (!_isAcceptedByMe) {
        SystemNavigator.pop();
        return;
      }
      CallManager.instance.launchCallerPubkey = null;
      CallManager.instance.launchAutoAccept = false;
      CallManager.instance.launchMediaType = CallMediaType.voice;
      _openPipWindowIfLive();
      Navigator.of(context).pushReplacementNamed('/');
    } else {
      Navigator.of(context).pop();
    }
  }

  void _onCallEnded() {
    if (mounted) {
      _logCallEvent('Call ended callback: Closing screen');
      CallScreenNavigator._endedOnScreen = true;
      if (ModalRoute.of(context)?.isCurrent == true) {
        _closeScreen();
      }
    }
  }

  void _onCallStateChanged(CallState state) {
    if (!mounted) return;

    _logCallEvent('ui_state_sync', {'state': state.toString()});

    final bool hasError;
    switch (state) {
      case CallState.active:
      case CallState.connecting:
      case CallState.reconnecting:
      case CallState.ringing:
      case CallState.initializing:
        hasError = false;
        break;
      case CallState.error:
        hasError = true;
        break;
      case CallState.idle:
      case CallState.ending:
        hasError = false;
        break;
    }

    // Navigation is intentionally kept outside setState: calling pop() from
    // inside a builder-style callback while the element tree is locked is
    // fragile and made the close order hard to reason about.
    setState(() {
      _hasError = hasError;
      _callEnded = trackCallEnded(ended: _callEnded, state: state);
    });
    _syncProximity();

    if (state == CallState.ending || state == CallState.idle) {
      _logCallEvent('closing_screen_due_to_terminal_state');
      CallScreenNavigator._endedOnScreen = true;
      if (ModalRoute.of(context)?.isCurrent == true) {
        // Pop now (on `ending`) so the route animation overlaps the teardown
        // that CallManager performs during its ~300 ms grace window.
        _closeScreen();
      }
    }
  }

  void _handleError(String error) {
    if (!mounted || _hasError || _isEndingCall) return;

    _logCallEvent('ui_error_handled', {'error': error});

    setState(() {
      _hasError = true;
      _errorMessage = error;
    });

    _scheduleAutoClose();
  }

  void _logCallEvent(String event, [Map<String, dynamic>? data]) {
    final now = DateTime.now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}.${now.millisecond.toString().padLeft(3, '0')}';
    debugPrint(
        '📞 [$timeStr] CallScreen: $event ${data != null ? '- $data' : ''}');
  }

  void _cancelTimer(Timer? timer) {
    timer?.cancel();
  }

  void _cancelAllTimers() {
    _cancelTimer(_errorAutoCloseTimer);
    _errorAutoCloseTimer = null;
  }

  void _cleanupResources() {
    _cancelAllTimers();
    _stopProximity();
    _callManager.remoteCameraOnNotifier.removeListener(_onRemoteCameraChanged);
    _callManager.remoteVideoRevisionNotifier
        .removeListener(_onRemoteCameraChanged);

    if (widget.isIncoming) {
      _callManager.incomingScreenAccept = null;
      _callManager.incomingScreenDecline = null;
    }

    _isInitializing = false;
    _isEndingCall = false;

    if (!kIsWeb) {
      final Brightness iconBrightness = _themeBrightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark;
      Future.delayed(const Duration(milliseconds: 300), () {
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: iconBrightness,
          systemNavigationBarIconBrightness: iconBrightness,
        ));
      });
    }

    _removeAllCallbacks();
    widget.onClose();
  }

  void _removeAllCallbacks() {
    for (final id in _callbackIds) {
      try {
        _callManager.removeConnectionCallback(id);
        _callManager.removeErrorCallback(id);
        _callManager.removeCallEndedCallback(id);
        _callManager.removeStateChangeCallback(id);
      } catch (e) {
        debugPrint('Error removing callback: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final isRoot = ModalRoute.of(context)?.isFirst == true;
    return PopScope(
      canPop: !isRoot,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          _logCallEvent('navigating_to_background');
          _openPipWindowIfLive();
        } else {
          _minimize();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: _isVideoSession
            ? _buildVideoBody()
            : Stack(
                children: [
                  SafeArea(
                    // The header area scrolls when the screen is short, while the
                    // control bar stays pinned at the bottom. This replaces the
                    // IntrinsicHeight + Spacer combo, which forced an expensive
                    // double layout pass on every rebuild.
                    child: Column(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            child: Column(
                              children: [
                                Align(
                                  alignment: Alignment.topLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                        left: 10, top: 10),
                                    child: IconButton(
                                      icon: const Icon(
                                          Icons.close_fullscreen_rounded,
                                          size: 35),
                                      color: ChatmeColors.textSecondary,
                                      onPressed: _minimize,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                _buildHeaderSection(isDark),
                                if (_hasError) _buildErrorDisplay(isDark),
                              ],
                            ),
                          ),
                        ),
                        RepaintBoundary(
                          child: _buildControlSection(isDark),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildVideoBody() {
    return VideoCallView(
      peerName: widget.peerName,
      peerPubkey: widget.peerPubkey,
      peerColor: widget.peerColor,
      isIncoming: widget.isIncoming,
      relay: widget.relay,
      callState: _callManager.callState,
      isAcceptedByMe: _isAcceptedByMe,
      hasError: _hasError,
      errorMessage: _errorMessage,
      callEnded: _callEnded,
      isMuted: _callManager.isMuted,
      isSpeakerOn: _callManager.isSpeakerOn,
      isCameraOn: _callManager.isCameraOn,
      isRemoteCameraOn: _callManager.isRemoteCameraOn,
      isFrontCamera: _callManager.isFrontCamera,
      localRenderer: _callManager.localRenderer,
      remoteRenderer: _callManager.remoteRenderer,
      onAccept: _acceptIncomingCall,
      onEnd: _endCall,
      onMinimize: _minimize,
      onCamera: _toggleCamera,
      onMute: _toggleMute,
      onSpeaker: _toggleSpeaker,
      onSwitchCamera: _switchCamera,
      animateEntry: widget.animateEntry,
      compact: useCallPipLayout(
        inPictureInPicture: CallPipBridge.inPictureInPicture.value,
        callEnded: _callEnded,
      ),
    );
  }

  Widget _buildHeaderSection(bool isDark) {
    final stateText = _getStateText();

    return Center(
      child: Column(
        children: [
          // End-to-end encryption label (plain, no background)
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_outline,
                size: 13,
                color: ChatmeColors.textMuted,
              ),
              SizedBox(width: 6),
              Text(
                'End-to-end encrypted',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: ChatmeColors.textMuted,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // profile picture
          UserAvatar(
            pubkey: widget.peerPubkey,
            name: widget.peerName,
            radius: 50,
            relayManager: widget.relay,
          ),
          const SizedBox(height: 25),
          Text(
            widget.peerName,
            style: const TextStyle(
              fontSize: 24,
              color: ChatmeColors.textPrimary,
              fontWeight: FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          _buildStatusTextWidget(isDark),
          if (stateText.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              stateText,
              style: const TextStyle(
                color: ChatmeColors.statusWarning,
                fontSize: 13,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusTextWidget(bool isDark) {
    if (_hasError) {
      return Text(
        _errorMessage ?? "Error",
        style: const TextStyle(
          color: ChatmeColors.statusDanger,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      );
    }

    if (_callManager.callState == CallState.active) {
      return const _CallDurationText(
        style: TextStyle(
          color: ChatmeColors.textPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      );
    }

    final CallType direction =
        widget.isIncoming ? CallType.incoming : CallType.outgoing;
    final String? liveLabel = callStatusText(
      state: _callManager.callState,
      direction: direction,
      mediaType: _isVideoSession ? CallMediaType.video : CallMediaType.voice,
    );
    final String statusStr = _callEnded
        ? callEndedLabel
        : liveLabel ??
            (widget.isIncoming
                ? incomingCallLabel(
                    _isVideoSession ? CallMediaType.video : CallMediaType.voice)
                : "Calling");

    return Text(
      statusStr,
      style: const TextStyle(
        color: ChatmeColors.textSubtle,
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  String _getStateText() {
    switch (_callManager.callState) {
      case CallState.initializing:
        return "";
      case CallState.reconnecting:
        return "";
      case CallState.error:
        return !_hasError ? "System Error" : "";
      default:
        return "";
    }
  }

  Widget _buildErrorDisplay(bool isDark) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChatmeColors.statusDanger.withAlpha(25),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ChatmeColors.statusDanger.withAlpha(76)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline,
              color: ChatmeColors.statusDanger, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _errorMessage ?? 'An error occurred',
              style: const TextStyle(
                color: ChatmeColors.statusDanger,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlSection(bool isDark) {
    // A reopened incoming screen (for example from the floating bar) must not
    // offer "Accept" once the call has already moved past the pre-answer state.
    final incomingPending = incomingActionsPending(
      isIncoming: widget.isIncoming,
      acceptedByMe: _isAcceptedByMe,
      state: _callManager.callState,
      callEnded: _callEnded,
    );

    return Container(
      padding: const EdgeInsets.only(top: 20, bottom: 32),
      child: CallControlBar(
        isDark: isDark,
        expanded: incomingPending || _showCallControls,
        showControls: _showCallControls,
        showAccept: incomingPending && !_hasError,
        isMuted: _callManager.isMuted,
        isSpeakerOn: _callManager.isSpeakerOn,
        onMute: _toggleMute,
        onSpeaker: _toggleSpeaker,
        onAccept: _acceptIncomingCall,
        onHangup: _endCall,
      ),
    );
  }

  bool get _showCallControls =>
      _callManager.callState == CallState.active ||
      _callManager.callState == CallState.reconnecting ||
      _isAcceptedByMe;

  void _onRemoteCameraChanged() {
    if (mounted) setState(() {});
  }

  void _onPipModeChanged() {
    if (mounted) setState(() {});
  }

  void _toggleCamera() {
    _callManager.toggleCamera();
    if (mounted) setState(() {});
  }

  Future<void> _switchCamera() async {
    await _callManager.switchCamera();
    if (mounted) setState(() {});
  }

  void _toggleMute() {
    _callManager.toggleMute();
    if (mounted) setState(() {});
  }

  Future<void> _toggleSpeaker() async {
    await _callManager.toggleSpeaker();
    _syncProximity();
    if (mounted) setState(() {});
  }
}

/// Dedicated widget that updates duration text locally every second
/// without rebuilding the entire CallScreen tree.
class _CallDurationText extends StatefulWidget {
  final TextStyle style;

  const _CallDurationText({required this.style});

  @override
  State<_CallDurationText> createState() => _CallDurationTextState();
}

class _CallDurationTextState extends State<_CallDurationText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = CallManager.instance.currentDuration;
    return Text(
      DurationUtils.formatClock(duration),
      style: widget.style,
    );
  }
}

// ==================== NAVIGATION HELPER ====================
class CallScreenNavigator {
  /// Guards against stacking multiple CallScreens on top of each other.
  ///
  /// A static flag is used instead of inspecting the top route name
  /// because `ModalRoute.of(context)` always returns null when the
  /// context comes from a global navigator key — the context belongs to
  /// the Navigator itself, not to any specific route. The previous
  /// implementation silently did nothing, allowing two offers to stack
  /// two CallScreens.
  static bool _isShowing = false;
  static final ValueNotifier<int> openScreensNotifier = ValueNotifier<int>(0);

  /// Set by the call screen when it closes because the call ended (not when the
  /// user minimizes it).
  static bool _endedOnScreen = false;

  static const MethodChannel _taskChannel =
      MethodChannel('com.chatme.app/task');

  /// Sends the app to the background while keeping the activity and the
  /// Flutter engine alive.
  static Future<void> _moveTaskToBack() async {
    if (kIsWeb) return;
    try {
      await _taskChannel.invokeMethod('moveToBack');
    } catch (e) {
      debugPrint('[CallScreenNavigator] moveToBack failed | $e');
    }
  }

  static Future<void> showCallScreen({
    required BuildContext context,
    required String peerName,
    required String peerPubkey,
    required bool isIncoming,
    required dynamic relay,
    required Color peerColor,
    String? remoteSdp,
    bool autoAccept = false,
    bool closeAppWhenCallEnds = false,
    CallMediaType mediaType = CallMediaType.voice,
    VoidCallback? onCallEnded,
  }) async {
    if (_isShowing) {
      debugPrint('[CallScreenNavigator] Call screen already active, ignoring');
      return;
    }

    _isShowing = true;
    _endedOnScreen = false;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          fullscreenDialog: true,
          // No RouteSettings(name: ...) here — the platform will fall back
          // to a generic name, so the web URL hash will not become
          // "#/call" and cannot be restored as a ghost call.
          builder: (context) => CallScreen(
            peerName: peerName,
            peerPubkey: peerPubkey,
            isIncoming: isIncoming,
            relay: relay,
            peerColor: peerColor,
            remoteSdp: remoteSdp,
            autoAccept: autoAccept,
            mediaType: mediaType,
            onClose: onCallEnded ?? () {},
          ),
        ),
      );
    } finally {
      _isShowing = false;
      // The call ended while the screen was open and the app was launched by
      // the ringing notification: send the task to the back. Finishing the
      // activity here would destroy the engine and make the next launch
      // cold-start, losing the page that was open before the call.
      if (callExitAction(
            closeAppWhenCallEnds: closeAppWhenCallEnds,
            endedOnScreen: _endedOnScreen,
          ) ==
          CallExitAction.moveTaskToBack) {
        _endedOnScreen = false;

        // Let stopCall finish first: it saves the call records after closing
        // the connection. The engine stays alive, so this is only about
        // finishing the teardown before the task leaves the foreground.
        for (int i = 0;
            i < 50 && CallManager.instance.callState != CallState.idle;
            i++) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        await Future.delayed(const Duration(milliseconds: 700));

        await _moveTaskToBack();
      }
    }
  }
}
