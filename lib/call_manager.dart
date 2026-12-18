// call_manager.dart

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:hive/hive.dart';
import 'package:permission_handler/permission_handler.dart';
import 'models/call_log.dart';
import 'models/contact.dart';
import 'chat_manager.dart';
import 'core/utils/bg_inbox.dart';
import 'core/utils/call_signal_push_id.dart';
import 'core/utils/call_status_text.dart';
import 'core/utils/reconnect_grace.dart';
import 'services/app_settings.dart';
import 'services/call_speaker_router.dart';
import 'services/network_manager.dart';
import 'relay_manager.dart';
import 'call.dart';
import 'notification_handler.dart';
import 'calls/call_media_constraints.dart';
import 'calls/call_media_type.dart';
import 'calls/call_signal_media.dart';

class CallConstants {
  // Signal types
  static const String signalOffer = 'offer';
  static const String signalAnswer = 'answer';
  static const String signalCandidate = 'candidate';
  static const String signalHangup = 'hangup';
  static const String signalRestartOffer = 'restart_offer';
  static const String signalCamera = 'camera';

  // WebRTC constants
  static const String trackAudio = 'audio';
  static const String trackVideo = 'video';
  static const String sdpOffer = 'offer';
  static const String sdpAnswer = 'answer';

  // Timeouts
  static const int connectionTimeoutSeconds = 30;
  static const int errorAutoCloseSeconds = 3;
  static const int reconnectionAttempts = 5;
  static const int reconnectionDelayBaseMs = 1000;
  static const int reconnectionDeadlineSeconds = 45;

  /// How long a transport loss is held back before it becomes the visible
  /// "Reconnecting" state.
  ///
  /// ICE `disconnected` can resolve on its own, and a remote hangup reaches
  /// Chatme through NIP-17 relays slightly after the media path closes. The
  /// window covers that relay latency so a normal hangup never flashes a
  /// reconnect state. Genuine losses still surface after the window.
  static const int reconnectionGraceMs = 4000;

  static Map<String, dynamic> getIceConfig() {
    return {
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'},
        {'urls': 'stun:stun1.l.google.com:19302'},
        {'urls': 'stun:stun.cloudflare.com:3478'},
        {'urls': 'stun:stun.relay.metered.ca:80'},
        {
          'urls': [
            'turn:openrelay.metered.ca:80',
            'turn:openrelay.metered.ca:443',
            'turn:openrelay.metered.ca:443?transport=tcp',
          ],
          'username': 'openrelayproject',
          'credential': 'openrelayproject',
        },
      ],
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 10,
    };
  }

  static const Map<String, dynamic> audioConstraints = {
    'audio': voiceAudioConstraints,
    'video': false,
  };
}

enum CallState {
  idle,
  initializing,
  ringing,
  connecting,
  active,
  reconnecting,
  ending,
  error
}

/// True while a call is being set up, ringing, connected or reconnecting.
bool isLiveCallState(CallState state) =>
    state == CallState.initializing ||
    state == CallState.ringing ||
    state == CallState.connecting ||
    state == CallState.active ||
    state == CallState.reconnecting;

/// True when [sender] is someone other than the person the live call is with.
/// Unknown values never block a signal, so a missing id cannot break a call.
bool isForeignCallSignal({
  required String? activePeer,
  required String? sender,
}) {
  if (activePeer == null || activePeer.isEmpty) return false;
  if (sender == null || sender.isEmpty) return false;
  return activePeer != sender;
}

/// True when a call is live and [caller] is a third person.
bool isCallBusyWithAnother({
  required CallState state,
  required String? activePeer,
  required String? caller,
}) =>
    isLiveCallState(state) &&
    isForeignCallSignal(activePeer: activePeer, sender: caller);

/// Remembers offers from a third person that were ignored during a call, so
/// their later cancel or timeout can still leave a missed call.
class ForeignOfferTracker {
  ForeignOfferTracker({
    this.window = const Duration(minutes: 3),
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Duration window;
  final int Function() _nowMs;
  final Map<String, _ForeignOffer> _offers = <String, _ForeignOffer>{};

  void remember(String sender,
      {CallMediaType mediaType = CallMediaType.voice}) {
    if (sender.isEmpty) return;
    _prune();
    _offers[sender] = _ForeignOffer(_nowMs(), mediaType);
  }

  /// True once per remembered offer, when [sender] cancels or times out.
  bool take(String sender) => takeMediaType(sender) != null;

  /// The media type of the remembered offer, once. Null when nothing is
  /// remembered (or the offer is older than [window]).
  CallMediaType? takeMediaType(String sender) {
    _prune();
    return _offers.remove(sender)?.mediaType;
  }

  void _prune() {
    final now = _nowMs();
    _offers.removeWhere((_, offer) => now - offer.atMs > window.inMilliseconds);
  }
}

class _ForeignOffer {
  final int atMs;
  final CallMediaType mediaType;

  const _ForeignOffer(this.atMs, this.mediaType);
}

enum CallType { outgoing, incoming }

class CallEvent {
  final String event;
  final DateTime timestamp;
  final Map<String, dynamic>? data;

  CallEvent(this.event, {this.data}) : timestamp = DateTime.now();

  @override
  String toString() =>
      '$event - ${timestamp.toIso8601String()} ${data != null ? '- $data' : ''}';
}

/// Incoming offer waiting for the user to tap Answer on the notification.
class PendingIncomingCall {
  final String callerPubkey;
  final String callerName;
  final Color callerColor;
  final String remoteSdp;
  final CallMediaType mediaType;
  final bool remoteCameraOn;
  final int receivedAtMs;

  PendingIncomingCall({
    required this.callerPubkey,
    required this.callerName,
    required this.callerColor,
    required this.remoteSdp,
    this.mediaType = CallMediaType.voice,
    this.remoteCameraOn = true,
  }) : receivedAtMs = DateTime.now().millisecondsSinceEpoch;
}

class CallManager {
  // Singleton
  static final CallManager instance = CallManager._internal();
  CallManager._internal();

  /// Set when an offer arrives and cleared when answered, declined or hung up.
  PendingIncomingCall? pendingIncoming;

  /// The push id of the remote hangup, so the local missed-call bubble and the
  /// FCM `call_cancel` notification claim the same dedup flag.
  String? pendingMissedCallId;

  /// Set when Answer was tapped before the offer arrived (cold start).
  String? autoAnswerPubkey;
  int autoAnswerAtMs = 0;

  /// Set when the app was opened by tapping or launching from the ringing
  /// call notification: show the call screen as soon as the offer arrives.
  bool openCallScreenOnOffer = false;
  int openCallScreenAtMs = 0;

  String? launchCallerPubkey;
  bool launchAutoAccept = false;

  /// Media type of the call that cold started the app from its notification.
  CallMediaType launchMediaType = CallMediaType.voice;

  /// Registered by an open incoming CallScreen, so the notification buttons
  /// can accept or decline through it.
  VoidCallback? incomingScreenAccept;
  VoidCallback? incomingScreenDecline;

  // WebRTC state
  rtc.RTCPeerConnection? _peerConnection;
  rtc.MediaStream? _localStream;
  rtc.RTCVideoRenderer? _remoteRenderer;
  rtc.RTCVideoRenderer? _localRenderer;

  /// The media negotiated for the current (or pending) call. Voice is the
  /// default so every existing caller keeps the old behaviour.
  CallMediaType _mediaType = CallMediaType.voice;
  bool _isCameraOn = false;
  bool _isFrontCamera = true;

  /// Camera state reported by the peer for the current video call.
  final ValueNotifier<bool> remoteCameraOnNotifier = ValueNotifier<bool>(true);

  /// Incremented whenever a remote video track is attached to [_remoteRenderer]
  /// so [CallScreen] / [VideoCallView] rebuild even if the audio track
  /// arrived earlier on the same [MediaStream].
  final ValueNotifier<int> remoteVideoRevisionNotifier = ValueNotifier<int>(0);

  rtc.MediaStream? _remoteFallbackStream;

  /// Native id of the remote video track, taken straight from `onTrack`. The
  /// Dart track list of a stream can be stale when audio arrived first.
  String? remoteVideoTrackId;

  String? activePeerName;
  String? activePeerPubkey;
  Color? activePeerColor;

  dynamic _currentRelay;
  String? _currentTargetPubkey;
  bool _isMakingOffer = false;

  /// True after the outgoing offer signal has been handed to the relay queue.
  /// A cancel before this point must not send any call signal.
  bool _outgoingOfferDispatched = false;
  bool get outgoingOfferDispatched => _outgoingOfferDispatched;

  /// Whether ending/cancelling a call should notify the peer.
  ///
  /// An outgoing call that is cancelled before its offer was dispatched is a
  /// local-only abort: nothing was delivered, so no hangup/cancel is sent.
  /// Once the offer is dispatched (or the call connected / is incoming), the
  /// peer must be notified so it does not keep ringing.
  static bool shouldSendCallCancelSignal({
    required CallType direction,
    required bool wasConnected,
    required bool outgoingOfferDispatched,
  }) {
    if (direction != CallType.outgoing) return true;
    if (wasConnected) return true;
    return outgoingOfferDispatched;
  }

  /// Guards against double-processing of the SDP answer when the same
  /// signal arrives via multiple relays or duplicate routes. Set to true
  /// before awaiting setRemoteDescription, reset on failure.
  bool _answerProcessed = false;

  /// ICE restart bookkeeping. Only the callee creates restart offers, each
  /// carrying a rising sequence number. The caller answers only offers newer
  /// than the last one it handled, and the callee ignores answers that do not
  /// match its latest offer, so stale or replayed signals change nothing.
  int _restartSeq = 0;
  int _lastRestartSeq = 0;
  bool _isNegotiating = false;
  String? _queuedRestartSdp;
  int _queuedRestartSeq = 0;

  CallType currentCallDirection = CallType.outgoing;
  bool _wasCallConnected = false;

  static CallState _sharedCallState = CallState.idle;
  static final ValueNotifier<CallState> _sharedNotifier =
      ValueNotifier(CallState.idle);
  int _actualSeconds = 0;
  Timer? _durationTimer;
  DateTime? callStartTime;
  int _reconnectAttempts = 0;
  bool _isDisposing = false;

  bool _isMuted = false;
  // _speakerOn is the last route WebRTC accepted; _speakerRequested follows
  // the latest tap so rapid taps alternate instead of being dropped.
  bool _speakerOn = false;
  bool _speakerRequested = false;
  int _speakerRequestId = 0;

  late final CallSpeakerRouter _speakerRouter = CallSpeakerRouter(
    viaWebRtc: (on) => rtc.Helper.setSpeakerphoneOn(on),
    viaNative: (on) => _setNativeSpeakerphone(on),
  );

  /// Completes when ICE gathering finishes (or after a timeout).
  /// Used by vanilla-ICE mode: instead of trickling candidates over
  /// individual signals, we wait for gathering to complete and let the
  /// candidates be embedded inside the SDP, so the whole call fits in
  /// 3-4 signals (offer, ringing, answer, hangup).
  Completer<void>? _iceGatheringCompleter;

  Timer? _statsTimer;
  Timer? _reconnectTimer;
  Timer? _connectionTimeoutTimer;
  Timer? _reconnectDeadlineTimer;

  /// Holds the visible "Reconnecting" state back for a short window.
  ///
  /// See [CallConstants.reconnectionGraceMs] for why this exists.
  late final ReconnectGrace _reconnectGrace = ReconnectGrace(
    duration: const Duration(milliseconds: CallConstants.reconnectionGraceMs),
    onElapsed: _onReconnectGraceElapsed,
  );

  final Map<String, ValueChanged<CallState>> _stateChangeCallbacks = {};
  final Map<String, ValueChanged<String?>> _errorCallbacks = {};
  final Map<String, VoidCallback> _callEndedCallbacks = {};
  final Map<String, VoidCallback> _connectionCallbacks = {};

  final List<CallEvent> _callLog = [];

  // Public getters
  bool get isMuted => _isMuted;
  bool get isSpeakerOn => _speakerRequested;
  rtc.RTCVideoRenderer? get remoteRenderer => _remoteRenderer;
  rtc.RTCVideoRenderer? get localRenderer => _localRenderer;
  CallMediaType get mediaType => _mediaType;
  bool get isVideoCall => _mediaType.isVideo;
  bool get isCameraOn => _isCameraOn;

  /// True only while a real camera track exists. A video call that fell back
  /// to audio has none, even though its media type is still video.
  bool get _hasLocalVideoTrack =>
      _localStream?.getVideoTracks().isNotEmpty ?? false;
  bool get isFrontCamera => _isFrontCamera;
  bool get isRemoteCameraOn => remoteCameraOnNotifier.value;
  List<CallEvent> get callLog => List.unmodifiable(_callLog);
  CallState get callState => _sharedCallState;
  bool get wasCallConnected => _wasCallConnected;
  ValueNotifier<CallState> get callStateNotifier => _sharedNotifier;

  // Callback management
  String addConnectionCallback(VoidCallback callback) {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _connectionCallbacks[id] = callback;
    return id;
  }

  void removeConnectionCallback(String id) {
    _connectionCallbacks.remove(id);
  }

  String addErrorCallback(ValueChanged<String?> callback) {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _errorCallbacks[id] = callback;
    return id;
  }

  void removeErrorCallback(String id) {
    _errorCallbacks.remove(id);
  }

  String addCallEndedCallback(VoidCallback callback) {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _callEndedCallbacks[id] = callback;
    return id;
  }

  void removeCallEndedCallback(String id) {
    _callEndedCallbacks.remove(id);
  }

  String addStateChangeCallback(ValueChanged<CallState> callback) {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _stateChangeCallbacks[id] = callback;
    return id;
  }

  void removeStateChangeCallback(String id) {
    _stateChangeCallbacks.remove(id);
  }

  void cleanupAllCallbacks() {
    _connectionCallbacks.clear();
    _errorCallbacks.clear();
    _callEndedCallbacks.clear();
    _stateChangeCallbacks.clear();
  }

  void setSessionInfo(String name, String pubkey, Color color) {
    activePeerName = name;
    activePeerPubkey = pubkey;
    activePeerColor = color;
  }

  /// Records the media type as soon as an offer arrives, before the user taps
  /// Answer, so the pending notification and any later teardown know it.
  void setSessionMediaType(CallMediaType mediaType) {
    _mediaType = mediaType;
    _isCameraOn = false;
    _isFrontCamera = true;
    remoteCameraOnNotifier.value = true;
  }

  /// Clears session info left behind by a declined (never answered) call.
  /// Does nothing while a call is in progress.
  void clearIdleSession() {
    if (_sharedCallState != CallState.idle) return;
    activePeerName = null;
    activePeerPubkey = null;
    activePeerColor = null;
    _outgoingOfferDispatched = false;
    currentCallDirection = CallType.outgoing;
  }

  static const MethodChannel _taskChannel =
      MethodChannel('com.chatme.app/task');

  Future<void> _setNativeCallActive(bool active) async {
    if (kIsWeb) return;
    try {
      await _taskChannel.invokeMethod('setCallActive', active);
    } catch (_) {}
  }

  Future<void> _setNativeSpeakerphone(bool enabled) async {
    if (kIsWeb) return;
    try {
      await _taskChannel.invokeMethod('setSpeakerphone', enabled);
    } catch (e) {
      debugPrint('[Call] setNativeSpeakerphone failed | $e');
    }
  }

  final ForeignOfferTracker _foreignOffers = ForeignOfferTracker();

  /// Called for every call signal. An offer from a third person that is
  /// ignored during a call is remembered, and their later hangup writes the
  /// missed call the live call never let ring.
  Future<void> noteThirdPartySignal({
    required String type,
    required String sender,
    required String eventId,
    required bool ignored,
    CallMediaType mediaType = CallMediaType.voice,
  }) async {
    if (sender.isEmpty) return;
    if (type == CallConstants.signalOffer && ignored) {
      _foreignOffers.remember(sender, mediaType: mediaType);
      return;
    }
    if (type != CallConstants.signalHangup) return;
    final offeredMedia = _foreignOffers.takeMediaType(sender);
    if (offeredMedia == null || eventId.isEmpty) return;
    await _saveMissedCallFrom(
      sender,
      CallSignalPushId.cancel(eventId),
      mediaType: offeredMedia,
    );
  }

  Future<void> _saveMissedCallFrom(
    String peer,
    String bubbleId, {
    CallMediaType mediaType = CallMediaType.voice,
  }) async {
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final bubbleKey = await ChatManager.instance.saveCallBubble(
        myPubkey: AppSettings.instance.myPubkey,
        peerPubkey: peer,
        direction: 'missed',
        durationSeconds: 0,
        timestampMs: nowMs,
        messageId: bubbleId,
        mediaType: mediaType,
      );
      if (bubbleKey == null) return;
      if (!Hive.isBoxOpen('call_logs')) return;

      final logs = Hive.box<CallLog>('call_logs');
      if (logs.containsKey(bubbleId)) return;
      final contact = Hive.isBoxOpen('contacts')
          ? Hive.box<Contact>('contacts').get(peer)
          : null;
      await logs.put(
        bubbleId,
        CallLog(
          id: bubbleId,
          peerPubkey: peer,
          peerName: contact?.displayName ?? AppSettings.formatDisplayName(peer),
          direction: 'missed',
          mediaType: mediaType.wireValue,
          timestamp: nowMs,
          durationSeconds: 0,
        ),
      );
    } catch (e) {
      debugPrint('[Call] Missed call from another contact not saved | $e');
    }
  }

  bool _activeCallMarkerOn = false;

  /// Lets the background isolate know a call is running, so a push from a
  /// third person cannot ring over it.
  void _syncActiveCallMarker(CallState state) {
    if (state == CallState.ending) return;
    final live = isLiveCallState(state);
    if (!live && !_activeCallMarkerOn) return;
    final peer = activePeerPubkey ?? _currentTargetPubkey ?? '';
    if (live && peer.isEmpty) return;
    _activeCallMarkerOn = live;
    unawaited(BgInbox.setCallActive(live ? peer : null));
  }

  // State management
  void _setCallState(CallState newState) {
    if (_sharedCallState == newState) return;
    _sharedCallState = newState;
    _syncActiveCallMarker(newState);

    if (newState == CallState.active) {
      _wasCallConnected = true;
      callStartTime ??= DateTime.now();
      _durationTimer?.cancel();
      _durationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        _actualSeconds++;
      });
    } else if (newState == CallState.idle) {
      _durationTimer?.cancel();
      _durationTimer = null;
      _actualSeconds = 0;
      callStartTime = null;
      activePeerName = null;
      activePeerPubkey = null;
      activePeerColor = null;
      _speakerOn = false;
      _speakerRequested = false;
      _speakerRequestId++;
      unawaited(_speakerRouter.resetAfterCall());

      // Reset the "was connected" flag so the next incoming call
      // starts from a clean slate. Without this reset, a call that
      // connected successfully leaves _wasCallConnected = true, and
      // a subsequent unanswered call would be mislabeled as
      // "Incoming Call" instead of "Missed Call".
      _wasCallConnected = false;
    }

    if (isLiveCallState(newState)) {
      NotificationHandler.startOngoingCall(
        peerName: activePeerName ?? 'Contact',
        peerPubkey: activePeerPubkey ?? '',
        startedAtMs: (callStartTime ?? DateTime.now()).millisecondsSinceEpoch,
        mediaType: _mediaType,
        withCamera: _hasLocalVideoTrack,
        status: callStatusText(
          state: newState,
          direction: currentCallDirection,
        ),
      );
    } else if (newState == CallState.idle ||
        newState == CallState.ending ||
        newState == CallState.error) {
      NotificationHandler.stopOngoingCall();
    }

    if (newState == CallState.initializing) {
      _setNativeCallActive(true);
    } else if (newState == CallState.idle) {
      _setNativeCallActive(false);
    }

    _sharedNotifier.value = newState;
    _logCallEvent('state_change', {'to': newState.toString()});

    for (final callback in _stateChangeCallbacks.values) {
      try {
        callback(newState);
      } catch (e) {
        debugPrint('[Call] State change callback error | $e');
      }
    }
  }

  int get currentDuration => _actualSeconds;

  // Event logging
  void _logCallEvent(String event, [Map<String, dynamic>? data]) {
    final callEvent = CallEvent(event, data: data);
    _callLog.add(callEvent);
    debugPrint('[Call] Event: $callEvent');
  }

  // Public interface
  void startCallFlow({
    required BuildContext context,
    required String peerName,
    required String peerPubkey,
    required dynamic relay,
    required Color peerColor,
    CallMediaType mediaType = CallMediaType.voice,
  }) {
    currentCallDirection = CallType.outgoing;
    _wasCallConnected = false;
    setSessionMediaType(mediaType);
    setSessionInfo(peerName, peerPubkey, peerColor);

    Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        // No RouteSettings(name: ...) — see CallScreenNavigator for
        // rationale. Prevents the web URL hash from becoming "#/call"
        // and being restored as a ghost call on hot restart.
        builder: (context) => CallScreen(
          peerName: activePeerName ?? peerName,
          peerPubkey: activePeerPubkey ?? peerPubkey,
          relay: relay,
          isIncoming: false,
          peerColor: activePeerColor ?? peerColor,
          mediaType: mediaType,
          onClose: () {
            debugPrint('[Call] Screen closed');
          },
        ),
      ),
    );

    // NOTE: the offer is started by CallScreen itself (after the route
    // transition completes). Starting it here as well used to race with the
    // screen's own start path, doing the same heavy WebRTC setup twice.
  }

  // Audio device management
  /// Prepares the microphone and, for a video call, the front camera.
  ///
  /// The default is [CallMediaType.voice], so every existing caller keeps the
  /// exact audio-only path it used before video support. If the camera is
  /// unavailable the call degrades to audio instead of failing outright.
  Future<void> initAudio({
    CallMediaType mediaType = CallMediaType.voice,
  }) async {
    _mediaType = mediaType;
    _isCameraOn = false;
    _isFrontCamera = true;
    try {
      _logCallEvent('init_audio_started');

      // Explicitly check and request microphone permission before accessing
      // getUserMedia. On cold start or first-time foreground call, the OS
      // permission prompt may appear too late, causing getUserMedia to fail
      // silently and the call to disconnect immediately.
      if (!kIsWeb) {
        try {
          var status = await Permission.microphone.status;
          if (!status.isGranted) {
            status = await Permission.microphone.request();
            if (!status.isGranted) {
              throw Exception('Microphone permission denied');
            }
          }
        } catch (e) {
          _logCallEvent('permission_check_failed', {'error': e.toString()});
          debugPrint(
              '[Call] Permission check failed, relying on native prompt: $e');
        }
      }

      bool useVideo = mediaType.isVideo;
      if (useVideo && !kIsWeb) {
        useVideo = await _ensureCameraPermission();
        if (!useVideo) _logCallEvent('video_degraded_camera_denied');
      }

      if (useVideo && _localRenderer == null) {
        _localRenderer = rtc.RTCVideoRenderer();
        await _localRenderer!.initialize();
        await Future.delayed(const Duration(milliseconds: 50));
      }

      if (_remoteRenderer == null) {
        _remoteRenderer = rtc.RTCVideoRenderer();
        await _remoteRenderer!.initialize();
        await Future.delayed(const Duration(milliseconds: 50));
      }

      final constraints = callMediaConstraints(
        useVideo ? CallMediaType.video : CallMediaType.voice,
        web: kIsWeb,
        quality: AppSettings.instance.videoCallQuality,
      );

      try {
        _localStream = await rtc.navigator.mediaDevices.getUserMedia(
          constraints,
        );
      } catch (e) {
        // A missing or busy camera must not kill an otherwise valid call.
        if (!useVideo) rethrow;
        _logCallEvent('video_degraded_no_camera', {'error': e.toString()});
        useVideo = false;
        _localStream = await rtc.navigator.mediaDevices.getUserMedia(
          callMediaConstraints(CallMediaType.voice, web: kIsWeb),
        );
        await _disposeLocalRenderer();
      }

      await Future.delayed(const Duration(milliseconds: 50));

      _isMuted = false;
      // WhatsApp starts a video call on loudspeaker; voice calls keep the
      // earpiece default they have always used.
      final bool defaultSpeaker = mediaType.isVideo;
      _speakerOn = defaultSpeaker;
      _speakerRequested = defaultSpeaker;
      _speakerRequestId++;

      if (!kIsWeb && _localStream!.getAudioTracks().isNotEmpty) {
        try {
          await _speakerRouter.setDuringCall(defaultSpeaker);
        } catch (e) {
          debugPrint('[Call] Cannot set speakerphone | $e');
        }
      }

      if (useVideo) {
        _isCameraOn = _localStream!.getVideoTracks().isNotEmpty;
        if (_isCameraOn && _localRenderer != null) {
          _localRenderer!.srcObject = _localStream;
        }
      }

      _logCallEvent('init_audio_completed', {
        'mediaType': _mediaType.wireValue,
        'hasAudio': _localStream!.getAudioTracks().isNotEmpty,
        'hasVideo': _localStream!.getVideoTracks().isNotEmpty,
        'isCameraOn': _isCameraOn,
      });
    } catch (e) {
      _logCallEvent('init_audio_failed', {'error': e.toString()});

      for (final callback in _errorCallbacks.values) {
        try {
          callback('Cannot access microphone.');
        } catch (e) {
          debugPrint('[Call] Error callback error | $e');
        }
      }
      rethrow;
    }
  }

  Future<bool> _ensureCameraPermission() async {
    try {
      var status = await Permission.camera.status;
      if (!status.isGranted) {
        status = await Permission.camera.request();
      }
      return status.isGranted;
    } catch (e) {
      _logCallEvent('camera_permission_check_failed', {
        'error': e.toString(),
      });
      debugPrint('[Call] Camera permission check failed | $e');
      return false;
    }
  }

  Future<void> _disposeLocalRenderer() async {
    final renderer = _localRenderer;
    if (renderer == null) return;
    _localRenderer = null;
    try {
      renderer.srcObject = null;
      await renderer.dispose();
    } catch (e) {
      debugPrint('[Call] Local renderer dispose failed | $e');
    }
  }

  void toggleMute() {
    if (_localStream == null || _localStream!.getAudioTracks().isEmpty) return;
    try {
      final track = _localStream!.getAudioTracks()[0];
      _isMuted = !_isMuted;
      track.enabled = !_isMuted;
      _logCallEvent('mute_toggled', {'isMuted': _isMuted});
    } catch (e) {
      debugPrint('[Call] Toggle mute failed | $e');
    }
  }

  Future<void> toggleSpeaker() async {
    if (_localStream == null || _localStream!.getAudioTracks().isEmpty) return;

    final requestId = ++_speakerRequestId;
    final next = !_speakerRequested;
    _speakerRequested = next;

    if (kIsWeb) {
      _speakerOn = next;
      debugPrint('[Call] Web speaker mode: $next');
      return;
    }

    try {
      await _speakerRouter.setDuringCall(next);
      _speakerOn = next;
      _logCallEvent('speaker_toggled', {'isSpeakerOn': next});
    } catch (e) {
      debugPrint('[Call] Toggle speaker failed | $e');
      if (requestId == _speakerRequestId) {
        _speakerRequested = _speakerOn;
      }
    }
  }

  /// Turns the outgoing camera on or off without renegotiating the call.
  ///
  /// The track stays in the stream (disabled frames are black) and the peer is
  /// told to show its "Camera off" placeholder instead of a frozen frame.
  void toggleCamera() {
    if (!isVideoCall || _localStream == null) return;
    final videoTracks = _localStream!.getVideoTracks();
    if (videoTracks.isEmpty) return;

    try {
      final track = videoTracks.first;
      final next = !track.enabled;
      track.enabled = next;
      _isCameraOn = next;
      _logCallEvent('camera_toggled', {'isCameraOn': next});
      _sendCameraSignal(next);
    } catch (e) {
      debugPrint('[Call] Toggle camera failed | $e');
    }
  }

  /// Switches between the front and back camera on a video call.
  Future<void> switchCamera() async {
    if (!isVideoCall || _localStream == null) return;
    final videoTracks = _localStream!.getVideoTracks();
    if (videoTracks.isEmpty) return;

    try {
      final switched = await rtc.Helper.switchCamera(videoTracks.first);
      if (switched) {
        _isFrontCamera = !_isFrontCamera;
      }
      _logCallEvent('camera_switched', {
        'switched': switched,
        'isFrontCamera': _isFrontCamera,
      });
    } catch (e) {
      _logCallEvent('camera_switch_failed', {'error': e.toString()});
      debugPrint('[Call] Switch camera failed | $e');
    }
  }

  void _sendCameraSignal(bool enabled) {
    final relay = _currentRelay;
    final peer = _currentTargetPubkey ?? activePeerPubkey;
    if (relay == null || peer == null || peer.isEmpty) return;
    try {
      relay.sendCallSignal(peer, {
        'type': CallConstants.signalCamera,
        'mediaType': _mediaType.wireValue,
        'cameraOn': enabled,
      });
    } catch (e) {
      debugPrint('[Call] Send camera signal failed | $e');
    }
  }

  // WebRTC peer connection
  Future<void> setupPeerConnection(
      String targetPubkey, dynamic relay, VoidCallback onConnected) async {
    if (_peerConnection != null) return;
    try {
      _logCallEvent('peerconnection_setup_started');
      _currentRelay = relay;
      _currentTargetPubkey = targetPubkey;

      _peerConnection =
          await rtc.createPeerConnection(CallConstants.getIceConfig(), {
        'mandatory': {},
        'optional': [
          {'DtlsSrtpKeyAgreement': true},
          {'googIPv6': true},
        ]
      });

      _setupConnectionEvents(targetPubkey, relay, onConnected);
      NetworkManager().addChangeListener(_onNetworkChanged);

      relay.onSignalReceived = (Map<String, dynamic> event) {
        _handleGlobalIncomingSignal(event);
      };

      if (_localStream != null) {
        for (final track in _localStream!.getTracks()) {
          await _peerConnection!.addTrack(track, _localStream!);
        }
      }
      _logCallEvent('peerconnection_setup_completed');
    } catch (e) {
      _peerConnection = null;

      for (final callback in _errorCallbacks.values) {
        try {
          callback('Failed to prepare connection.');
        } catch (e) {
          debugPrint('[Call] Error callback error | $e');
        }
      }
      rethrow;
    }
  }

  void _handleGlobalIncomingSignal(Map<String, dynamic> event) {
    try {
      final int? msgTimestamp = event['created_at'];

      // Reject signals that are more than 60 seconds old. This catches
      // genuine ghost signals from a previous call session without
      // rejecting legitimate candidates that were sent by the peer
      // during the call setup window.
      //
      // The previous implementation compared the signal's seconds-
      // truncated timestamp against a millisecond timestamp captured at
      // peer-connection setup. Because the peer starts sending ICE
      // candidates immediately after the offer, many candidates were
      // sent BEFORE setup completed on our side, so their timestamps
      // were older than `_lastProcessedTimestamp` by the time they
      // arrived — every such candidate was wrongly dropped as stale.
      if (msgTimestamp != null) {
        final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final int ageSec = nowSec - msgTimestamp;
        if (ageSec > 60) {
          debugPrint('[Call] Stale signal ignored (age=${ageSec}s)');
          return;
        }
      }

      final rawContent = event['content'] as String?;
      if (rawContent == null || !rawContent.trim().startsWith('{')) return;
      final data = jsonDecode(rawContent);
      if (data is! Map) return;

      // A third person calling, cancelling or sending candidates must never
      // touch the call that is already running.
      final sender = event['pubkey']?.toString();
      if (isForeignCallSignal(
        activePeer: _currentTargetPubkey ?? activePeerPubkey,
        sender: sender,
      )) {
        _logCallEvent('foreign_signal_ignored', {'type': data['type']});
        unawaited(noteThirdPartySignal(
          type: data['type']?.toString() ?? '',
          sender: sender ?? '',
          eventId: event['id']?.toString() ?? '',
          ignored: true,
          mediaType: callMediaTypeFromSignal(data),
        ));
        return;
      }

      switch (data['type']) {
        case 'ringing':
          if (_sharedCallState == CallState.initializing) {
            _logCallEvent('remote_is_ringing');
            _setCallState(CallState.ringing);
          }
          break;
        case CallConstants.signalHangup:
          _logCallEvent('remote_hangup_received_by_manager');
          stopCall();
          break;
        case CallConstants.signalCandidate:
          addCandidate(data['data']);
          break;
        case CallConstants.signalAnswer:
          final answerCameraOn = cameraEnabledFromSignal(data);
          if (answerCameraOn != null) {
            remoteCameraOnNotifier.value = answerCameraOn;
          }
          handleAnswer(
            data['data'],
            () {},
            seq: (data['seq'] as num?)?.toInt(),
          );
          break;
        case CallConstants.signalRestartOffer:
          _handleRestartOffer(
            data['data'],
            (data['seq'] as num?)?.toInt() ?? 0,
          );
          break;
        case CallConstants.signalCamera:
          final cameraOn = cameraEnabledFromSignal(data);
          if (cameraOn != null) {
            remoteCameraOnNotifier.value = cameraOn;
            _logCallEvent('remote_camera_changed', {'cameraOn': cameraOn});
          }
          break;
      }
    } catch (e) {
      debugPrint('[Call] Signal handling error | $e');
    }
  }

  void _setupConnectionEvents(
      String targetPubkey, dynamic relay, VoidCallback onConnected) {
    bool isRemoteTrackAttached = false;

    _peerConnection!.onTrack = (rtc.RTCTrackEvent event) async {
      final isAudioTrack = event.track.kind == 'audio';
      final isVideoTrack = event.track.kind == 'video';

      // A voice call never renders a remote video track, even if a peer sends
      // one by mistake. Video calls render both tracks from the same stream.
      if (isVideoTrack && !isVideoCall) return;

      rtc.MediaStream? stream =
          event.streams.isNotEmpty ? event.streams[0] : null;
      if (stream == null && (isAudioTrack || isVideoTrack)) {
        try {
          _remoteFallbackStream ??=
              await rtc.createLocalMediaStream('remote_stream');
          await _remoteFallbackStream!.addTrack(event.track);
          stream = _remoteFallbackStream;
        } catch (e) {
          debugPrint('[Call] Remote fallback stream failed | $e');
        }
      }
      if (stream == null) return;

      if (_remoteRenderer != null) {
        if (isVideoTrack) {
          // Reassign even when stream.id matches (e.g. audio arrived first) so
          // the renderer binds the newly added video track.
          _remoteRenderer!.srcObject = stream;
          remoteVideoTrackId = event.track.id;
          remoteVideoRevisionNotifier.value++;
          _logCallEvent('remote_video_attached');
        } else if (_remoteRenderer!.srcObject?.id != stream.id) {
          _remoteRenderer!.srcObject = stream;
          _logCallEvent('remote_track_attached');
        }
      }

      if (isAudioTrack && !isRemoteTrackAttached) {
        isRemoteTrackAttached = true;
        onConnected();

        for (final callback in _connectionCallbacks.values) {
          try {
            callback();
          } catch (e) {
            debugPrint('[Call] Connection callback error | $e');
          }
        }
      }
    };

    _peerConnection!.onIceConnectionState = (state) {
      _logCallEvent('ice_connection_state', {'state': state.toString()});
      if (state == rtc.RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == rtc.RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _reconnectGrace.cancel();
        _startQualityMonitoring();
        _reconnectAttempts = 0;
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        _reconnectDeadlineTimer?.cancel();
        _reconnectDeadlineTimer = null;
        // A late "connected" event must not revive a call that is already
        // tearing down or gone. Without this guard it would switch the state
        // back to `active`, restart the duration timer and re-arm the ongoing
        // notification while `stopCall` is still cleaning up.
        if (!_isDisposing &&
            _sharedCallState != CallState.ending &&
            _sharedCallState != CallState.idle) {
          _setCallState(CallState.active);
        }
        _connectionTimeoutTimer?.cancel();
      }
      if (state ==
          rtc.RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _handleTransportLoss();
      }
      if (state == rtc.RTCIceConnectionState.RTCIceConnectionStateFailed) {
        if (_wasCallConnected) {
          _handleTransportLoss();
        } else {
          _endAfterConnectionLoss();
        }
      }
    };

    // Vanilla-ICE mode: individual candidate events are intentionally
    // ignored. Instead, `_waitForIceGatheringComplete` waits until the
    // connection has finished gathering candidates, and the final SDP
    // (retrieved via `localDescription`) already contains them.
    //
    // This reduces the number of signals per call from ~30 to ~4, which
    // makes NIP-17 wrapping viable without UI freezes or signal drops.
    _peerConnection!.onIceCandidate = (rtc.RTCIceCandidate? candidate) {
      // Ignored — candidates are bundled into the SDP.
    };

    _peerConnection!.onIceGatheringState = (rtc.RTCIceGatheringState state) {
      _logCallEvent('ice_gathering_state', {'state': state.toString()});
      if (state == rtc.RTCIceGatheringState.RTCIceGatheringStateComplete) {
        if (_iceGatheringCompleter != null &&
            !_iceGatheringCompleter!.isCompleted) {
          _iceGatheringCompleter!.complete();
        }
      }
    };
  }

  /// Waits until ICE gathering is complete, or until [timeout] elapses.
  ///
  /// Used to implement vanilla-ICE mode. Once gathering completes, the
  /// local SDP (obtainable via `_peerConnection.localDescription`) will
  /// contain all candidates, so we can send a single bundled signal
  /// instead of trickling individual candidates.
  Future<void> _waitForIceGatheringComplete({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (_peerConnection == null) return;

    if (_peerConnection!.iceGatheringState ==
        rtc.RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }

    final completer = Completer<void>();
    _iceGatheringCompleter = completer;

    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        _logCallEvent(
            'ice_gathering_timeout', {'timeout_s': timeout.inSeconds});
        completer.complete();
      }
    });

    await completer.future;
    timer.cancel();
    _iceGatheringCompleter = null;
  }

  bool _isOutgoingStartCancelled(String targetPubkey) {
    return _isDisposing ||
        _sharedCallState == CallState.ending ||
        _sharedCallState == CallState.idle ||
        _currentTargetPubkey != targetPubkey;
  }

  // Signaling handlers
  Future<void> makeOffer(
      String targetPubkey, dynamic relay, VoidCallback onConnected) async {
    if (_sharedCallState != CallState.idle || _isMakingOffer) {
      return;
    }

    _isMakingOffer = true;
    _answerProcessed = false;
    _outgoingOfferDispatched = false;
    _restartSeq = 0;
    _lastRestartSeq = 0;
    try {
      _logCallEvent('make_offer_started');
      _setCallState(CallState.initializing);
      _currentRelay = relay;
      _currentTargetPubkey = targetPubkey;
      _startConnectionTimeout();

      await Future.delayed(const Duration(milliseconds: 200));
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      await initAudio(mediaType: _mediaType);
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      await Future.delayed(const Duration(milliseconds: 200));
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      await setupPeerConnection(targetPubkey, relay, onConnected);
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      final offer = await _peerConnection!.createOffer(
        callOfferOptions(_mediaType),
      );
      if (_isOutgoingStartCancelled(targetPubkey)) return;
      await _peerConnection!.setLocalDescription(offer);
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      // Vanilla-ICE: wait for candidates to be gathered into the SDP so
      // we can send the offer in a single signal instead of trickling
      // 20+ candidate events.
      await _waitForIceGatheringComplete();
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      final finalSdp =
          (await _peerConnection!.getLocalDescription())?.sdp ?? offer.sdp;
      if (_isOutgoingStartCancelled(targetPubkey)) return;

      relay.sendCallSignal(targetPubkey, {
        'type': CallConstants.signalOffer,
        'data': finalSdp,
        'mediaType': _mediaType.wireValue,
        'cameraOn': _isCameraOn,
      });
      _outgoingOfferDispatched = true;
      _logCallEvent('offer_dispatched_waiting_for_ringing');
      // "Ringing" is only shown after the receiver's ringing ack arrives.
    } catch (e) {
      if (_isOutgoingStartCancelled(targetPubkey)) return;
      await stopCall();

      for (final callback in _errorCallbacks.values) {
        try {
          callback('Failed to start call.');
        } catch (e) {
          debugPrint('[Call] Error callback error | $e');
        }
      }
    } finally {
      _isMakingOffer = false;
    }
  }

  Future<void> handleOffer(
    String remoteSdp,
    String callerPubkey,
    dynamic relay,
    VoidCallback onConnected, {
    CallMediaType mediaType = CallMediaType.voice,
    bool remoteCameraOn = true,
  }) async {
    try {
      currentCallDirection = CallType.incoming;
      _wasCallConnected = false;
      _answerProcessed = false;
      _restartSeq = 0;
      _lastRestartSeq = 0;
      setSessionMediaType(mediaType);
      remoteCameraOnNotifier.value = remoteCameraOn;
      _logCallEvent('handle_offer_received_sending_ringing', {
        'mediaType': mediaType.wireValue,
        'remoteCameraOn': remoteCameraOn,
      });
      _setCallState(CallState.initializing);
      _currentRelay = relay;
      _currentTargetPubkey = callerPubkey;
      _startConnectionTimeout();

      relay.sendCallSignal(callerPubkey, {
        'type': 'ringing',
      });

      await initAudio(mediaType: mediaType);
      await setupPeerConnection(callerPubkey, relay, onConnected);

      await _peerConnection!
          .setRemoteDescription(rtc.RTCSessionDescription(remoteSdp, 'offer'));

      final answer = await _peerConnection!.createAnswer(
        callOfferOptions(mediaType),
      );
      await _peerConnection!.setLocalDescription(answer);

      // Move state to `connecting` BEFORE the ICE gathering wait.
      //
      // The `onIceConnectionState` callback may fire and set state to
      // `active` while we are still blocked in
      // `_waitForIceGatheringComplete()`. If we transition to `connecting`
      // after that, we would overwrite `active` with `connecting`, leaving
      // the UI stuck on "Connecting" even though audio is already flowing.
      //
      // Setting it here (before the blocking wait) ensures the state
      // transition happens in the correct order regardless of how fast
      // ICE negotiation completes.
      _setCallState(CallState.connecting);

      // Vanilla-ICE: same as makeOffer — embed candidates in the answer.
      await _waitForIceGatheringComplete();

      final finalSdp =
          (await _peerConnection!.getLocalDescription())?.sdp ?? answer.sdp;

      relay.sendCallSignal(callerPubkey, {
        'type': CallConstants.signalAnswer,
        'data': finalSdp,
        'mediaType': _mediaType.wireValue,
        'cameraOn': _isCameraOn,
      });
    } catch (e) {
      debugPrint('[Call] Handle offer failed | $e');
      await stopCall();
    }
  }

  Future<void> handleAnswer(String sdp, VoidCallback onConnected,
      {int? seq}) async {
    if (_peerConnection == null || _isDisposing) return;

    if (seq != null && seq != _restartSeq) {
      _logCallEvent(
          'restart_answer_ignored', {'seq': seq, 'expected': _restartSeq});
      return;
    }

    // Guard against duplicate answers. The relay layer can deliver the
    // same signal via multiple relays, and multiple routes in the signal
    // dispatch path may call this method more than once for a single
    // answer event. Without this flag, both calls enter the try block,
    // the first succeeds and flips the signaling state to "stable",
    // and the second throws InvalidStateError.
    if (_answerProcessed) return;

    if (_peerConnection!.signalingState ==
        rtc.RTCSignalingState.RTCSignalingStateStable) {
      debugPrint('[Call] Connection already stable, skipping duplicate answer');
      return;
    }

    _answerProcessed = true;
    try {
      if (seq == null) {
        _setCallState(CallState.connecting);
      }
      _logCallEvent('setting_remote_description_answer');
      await _peerConnection!
          .setRemoteDescription(rtc.RTCSessionDescription(sdp, 'answer'));
    } catch (e) {
      // Allow a retry if the SDP was rejected for a transient reason.
      _answerProcessed = false;
      _logCallEvent('handle_answer_error', {'error': e.toString()});
    }
  }

  Future<void> addCandidate(Map<String, dynamic> candidateData) async {
    if (_peerConnection == null || _isDisposing) return;
    try {
      final String candidateStr = candidateData['candidate']?.toString() ?? '';
      if (candidateStr.isEmpty) return;

      int mLineIndex = 0;
      final rawIndex = candidateData['sdpMLineIndex'];
      if (rawIndex is int) {
        mLineIndex = rawIndex;
      } else if (rawIndex is String) {
        mLineIndex = int.tryParse(rawIndex) ?? 0;
      }

      final iceCandidate = rtc.RTCIceCandidate(
          candidateStr, candidateData['sdpMid']?.toString() ?? '0', mLineIndex);

      // On web, wait until signaling state is ready
      if (kIsWeb) {
        int retry = 0;
        while (_peerConnection != null &&
            _peerConnection!.signalingState ==
                rtc.RTCSignalingState.RTCSignalingStateHaveLocalOffer &&
            retry < 15) {
          await Future.delayed(const Duration(milliseconds: 200));
          retry++;
        }
      }

      await _peerConnection!.addCandidate(iceCandidate);
      debugPrint('[Call] Candidate added');
    } catch (e) {
      debugPrint('[Call] Candidate error ignored | $e');
    }
  }

  // Connection management
  void _startConnectionTimeout() {
    _connectionTimeoutTimer?.cancel();
    _connectionTimeoutTimer = Timer(const Duration(seconds: 30), () async {
      if (_sharedCallState != CallState.active) {
        if (_currentRelay != null &&
            _currentTargetPubkey != null &&
            shouldSendCallCancelSignal(
              direction: currentCallDirection,
              wasConnected: _wasCallConnected,
              outgoingOfferDispatched: _outgoingOfferDispatched,
            )) {
          _currentRelay
              .sendCallSignal(_currentTargetPubkey!, hangupSignal(_mediaType));
        }
        await stopCall();
      }
    });
  }

  Future<void> _endAfterConnectionLoss() async {
    _reconnectDeadlineTimer?.cancel();
    _reconnectDeadlineTimer = null;
    if (_sharedCallState == CallState.idle ||
        _sharedCallState == CallState.ending) {
      return;
    }
    _logCallEvent('connection_lost_ending_call');
    await stopCall(
      sendHangupSignal: true,
      targetPubkey: _currentTargetPubkey,
      relay: _currentRelay,
    );
  }

  /// Reacts to an ICE `disconnected`/`failed` on a call that had connected.
  ///
  /// The visible "Reconnecting" state is held back by [ReconnectGrace] so a
  /// transient blip or a remote hangup that is still travelling through the
  /// NIP-17 relays does not flash a reconnect banner. While the window is
  /// pending the call stays `active`, and the duration timer keeps running.
  void _handleTransportLoss() {
    if (!_wasCallConnected) return;
    if (_isDisposing ||
        _sharedCallState == CallState.idle ||
        _sharedCallState == CallState.ending) {
      return;
    }
    if (_sharedCallState == CallState.reconnecting) {
      // Already surfaced; the deadline and restart timers are already running.
      // Re-entering here on every ICE event would keep delaying the restart.
      return;
    }
    if (_reconnectGrace.start()) {
      _logCallEvent('reconnect_grace_started', {
        'grace_ms': CallConstants.reconnectionGraceMs,
      });
    }
  }

  void _onReconnectGraceElapsed() {
    if (_isDisposing ||
        _sharedCallState == CallState.idle ||
        _sharedCallState == CallState.ending) {
      return;
    }
    _logCallEvent('reconnect_grace_elapsed');
    _attemptReconnection();
  }

  Future<void> _attemptReconnection() async {
    if (_isDisposing ||
        _sharedCallState == CallState.idle ||
        _sharedCallState == CallState.ending) {
      return;
    }
    _setCallState(CallState.reconnecting);
    _reconnectDeadlineTimer ??= Timer(
      const Duration(seconds: CallConstants.reconnectionDeadlineSeconds),
      _endAfterConnectionLoss,
    );
    if (currentCallDirection == CallType.incoming) {
      _scheduleRestartOffer(const Duration(seconds: 2));
    }
  }

  bool get _relayReady {
    final relay = _currentRelay;
    return relay is RelayManager && relay.isConnected.value;
  }

  void _kickRelay() {
    final relay = _currentRelay;
    if (relay is RelayManager) relay.connectIfNeeded();
  }

  void _onNetworkChanged() {
    if (_sharedCallState != CallState.reconnecting) return;
    if (currentCallDirection != CallType.incoming) return;
    _logCallEvent('network_changed_during_reconnect');
    _kickRelay();
    _scheduleRestartOffer(const Duration(seconds: 1));
  }

  void _scheduleRestartOffer(Duration delay) {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, _runRestartAttempt);
  }

  Future<void> _runRestartAttempt() async {
    if (_isDisposing || _sharedCallState != CallState.reconnecting) return;
    if (currentCallDirection != CallType.incoming) return;
    if (_reconnectAttempts >= CallConstants.reconnectionAttempts) return;

    // An answer was just applied and ICE is still checking the new
    // candidates, so give it time before starting another restart.
    if (_peerConnection?.iceConnectionState ==
        rtc.RTCIceConnectionState.RTCIceConnectionStateChecking) {
      _scheduleRestartOffer(const Duration(seconds: 8));
      return;
    }

    // A signal sent while no relay is connected is dropped, so do not spend
    // an attempt until the relay connection is back.
    if (!_relayReady) {
      _kickRelay();
      _scheduleRestartOffer(const Duration(seconds: 2));
      return;
    }

    await _sendRestartOffer();
    if (_sharedCallState == CallState.reconnecting) {
      _scheduleRestartOffer(const Duration(seconds: 8));
    }
  }

  String _sdpUfrag(String? sdp) =>
      RegExp(r'a=ice-ufrag:(\S+)').firstMatch(sdp ?? '')?.group(1) ?? '';

  int _sdpCandidateCount(String? sdp) =>
      RegExp(r'a=candidate:').allMatches(sdp ?? '').length;

  Future<void> _awaitGathering(
      Completer<void> completer, Duration timeout) async {
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        _logCallEvent(
            'ice_gathering_timeout', {'timeout_s': timeout.inSeconds});
        completer.complete();
      }
    });
    await completer.future;
    timer.cancel();
    if (identical(_iceGatheringCompleter, completer)) {
      _iceGatheringCompleter = null;
    }
  }

  Future<void> _sendRestartOffer() async {
    final pc = _peerConnection;
    if (pc == null || _isDisposing || _isNegotiating) return;
    if (_currentRelay == null || _currentTargetPubkey == null) return;

    final signaling = pc.signalingState;
    if (signaling != rtc.RTCSignalingState.RTCSignalingStateStable &&
        signaling != rtc.RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
      _logCallEvent('ice_restart_skipped', {'signaling': signaling.toString()});
      return;
    }

    _isNegotiating = true;
    try {
      _reconnectAttempts++;
      _restartSeq++;
      _answerProcessed = false;

      final oldUfrag = _sdpUfrag((await pc.getLocalDescription())?.sdp);
      await pc.restartIce();
      final offer = await pc.createOffer({
        ...callOfferOptions(_mediaType),
        'iceRestart': true,
        'mandatory': {'IceRestart': true},
      });

      final gathering = Completer<void>();
      _iceGatheringCompleter = gathering;
      await pc.setLocalDescription(offer);
      await _awaitGathering(gathering, const Duration(seconds: 4));

      final finalSdp = (await pc.getLocalDescription())?.sdp ?? offer.sdp;
      _logCallEvent('ice_restart_offer_sent', {
        'seq': _restartSeq,
        'attempt': _reconnectAttempts,
        'old_ufrag': oldUfrag,
        'new_ufrag': _sdpUfrag(finalSdp),
        'candidates': _sdpCandidateCount(finalSdp),
      });

      _currentRelay.sendCallSignal(_currentTargetPubkey!, {
        'type': CallConstants.signalRestartOffer,
        'seq': _restartSeq,
        'data': finalSdp,
      });
    } catch (e) {
      _logCallEvent('ice_restart_offer_error', {'error': e.toString()});
    } finally {
      _isNegotiating = false;
    }
  }

  Future<void> _handleRestartOffer(String sdp, int seq) async {
    if (_peerConnection == null || _isDisposing) return;
    if (currentCallDirection != CallType.outgoing) return;
    if (_sharedCallState != CallState.active &&
        _sharedCallState != CallState.reconnecting) {
      return;
    }
    if (seq <= _lastRestartSeq) {
      _logCallEvent(
          'ice_restart_offer_ignored', {'seq': seq, 'last': _lastRestartSeq});
      return;
    }

    // Offers replayed by the relay can arrive together. Keep only the newest
    // while one is being answered.
    if (_isNegotiating) {
      if (seq > _queuedRestartSeq) {
        _queuedRestartSdp = sdp;
        _queuedRestartSeq = seq;
      }
      return;
    }

    _isNegotiating = true;
    try {
      var currentSdp = sdp;
      var currentSeq = seq;
      while (true) {
        if (currentSeq > _lastRestartSeq) {
          await _answerRestartOffer(currentSdp, currentSeq);
        }
        final queued = _queuedRestartSdp;
        if (queued == null) break;
        currentSdp = queued;
        currentSeq = _queuedRestartSeq;
        _queuedRestartSdp = null;
        _queuedRestartSeq = 0;
      }
    } finally {
      _isNegotiating = false;
    }
  }

  Future<void> _answerRestartOffer(String sdp, int seq) async {
    final pc = _peerConnection;
    if (pc == null || _isDisposing) return;
    if (_currentRelay == null || _currentTargetPubkey == null) return;

    if (pc.signalingState != rtc.RTCSignalingState.RTCSignalingStateStable) {
      _logCallEvent('ice_restart_offer_ignored', {
        'seq': seq,
        'signaling': pc.signalingState.toString(),
      });
      return;
    }

    _lastRestartSeq = seq;
    try {
      _logCallEvent('ice_restart_offer_received', {
        'seq': seq,
        'ufrag': _sdpUfrag(sdp),
        'candidates': _sdpCandidateCount(sdp),
      });
      await pc.setRemoteDescription(rtc.RTCSessionDescription(sdp, 'offer'));
      final answer = await pc.createAnswer(
        callOfferOptions(_mediaType),
      );

      final gathering = Completer<void>();
      _iceGatheringCompleter = gathering;
      await pc.setLocalDescription(answer);
      await _awaitGathering(gathering, const Duration(seconds: 4));

      final finalSdp = (await pc.getLocalDescription())?.sdp ?? answer.sdp;
      _currentRelay.sendCallSignal(_currentTargetPubkey!, {
        'type': CallConstants.signalAnswer,
        'seq': seq,
        'data': finalSdp,
        'mediaType': _mediaType.wireValue,
        'cameraOn': _isCameraOn,
      });
      _logCallEvent('ice_restart_answer_sent', {
        'seq': seq,
        'ufrag': _sdpUfrag(finalSdp),
        'candidates': _sdpCandidateCount(finalSdp),
      });
    } catch (e) {
      _logCallEvent('ice_restart_answer_error', {'error': e.toString()});
    }
  }

  void _startQualityMonitoring() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (_peerConnection == null || _sharedCallState != CallState.active) {
        timer.cancel();
        return;
      }
      try {
        await _peerConnection!.getStats();
      } catch (e) {
        // Ignore stats errors
      }
    });
  }

  // Call lifecycle
  Future<void> stopCall({
    bool sendHangupSignal = false,
    String? targetPubkey,
    dynamic relay,
    bool byUser = false,
  }) async {
    if (_isDisposing) return;
    _isDisposing = true;
    _setCallState(CallState.ending);

    // Snapshot the call's identity NOW. The teardown below awaits (animation
    // grace window) and the user may start a new call meanwhile, which would
    // overwrite the active session before the call log is written.
    final String? peerPubkey = activePeerPubkey;
    final String? peerName = activePeerName;
    final int duration = _actualSeconds;
    final bool wasConnected = _wasCallConnected;
    final CallType directionType = currentCallDirection;
    final CallMediaType mediaType = _mediaType;

    try {
      _cancelAllTimers();
      NetworkManager().removeChangeListener(_onNetworkChanged);
      _isNegotiating = false;
      _queuedRestartSdp = null;
      _queuedRestartSeq = 0;

      if (sendHangupSignal && targetPubkey != null && relay != null) {
        relay.sendCallSignal(targetPubkey, hangupSignal(_mediaType));
      }

      await Future.delayed(const Duration(milliseconds: 300));

      if (_localStream != null) {
        _localStream!.getTracks().forEach((t) => t.stop());
        await _localStream!.dispose();
        _localStream = null;
      }

      if (_peerConnection != null) {
        await _peerConnection!.close();
        _peerConnection = null;
      }

      if (_remoteFallbackStream != null) {
        try {
          await _remoteFallbackStream!.dispose();
        } catch (_) {}
        _remoteFallbackStream = null;
      }

      // Keep the renderers initialized for the next call, but release the
      // textures so a camera or remote stream cannot stay alive after hangup.
      try {
        _localRenderer?.srcObject = null;
        _remoteRenderer?.srcObject = null;
        remoteVideoTrackId = null;
      } catch (e) {
        debugPrint('[Call] Renderer detach failed | $e');
      }

      _currentRelay?.onSignalReceived = null;
      _currentRelay = null;

      if (peerPubkey != null && peerPubkey.isNotEmpty) {
        // Determine the call direction label.
        //
        // For incoming calls, the distinction between "missed" and
        // "incoming" is whether the receiver took any action:
        //   - The receiver tapped accept (byUser or wasConnected) → 'incoming'
        //   - The receiver tapped end before accepting (byUser) → 'incoming'
        //   - The receiver did nothing and the call timed out or the
        //     caller hung up (neither flag) → 'missed'
        //
        // `wasConnected` alone is insufficient because ICE negotiation
        // takes a few seconds, and a user who taps "end" quickly (before
        // connect) would otherwise be mislabeled as "missed".
        String directionStr;
        if (directionType == CallType.incoming) {
          if (wasConnected || byUser) {
            directionStr = 'incoming';
          } else {
            directionStr = 'missed';
          }
        } else {
          directionStr = 'outgoing';
        }

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final bubbleId = pendingMissedCallId;
        pendingMissedCallId = null;
        final bubbleKey = await ChatManager.instance.saveCallBubble(
          myPubkey: AppSettings.instance.myPubkey,
          peerPubkey: peerPubkey,
          direction: directionStr,
          durationSeconds: duration,
          timestampMs: nowMs,
          messageId: bubbleId,
          mediaType: mediaType,
        );

        if (bubbleKey == null) {
          debugPrint('[Call] Skip call log: room bubble was not saved');
        } else {
          final name =
              (peerName != null && peerName.isNotEmpty) ? peerName : 'Kontak';
          final callLogEntry = CallLog(
            id: nowMs.toString(),
            peerPubkey: peerPubkey,
            peerName: name,
            direction: directionStr,
            mediaType: mediaType.wireValue,
            timestamp: nowMs,
            durationSeconds: duration,
          );

          try {
            if (Hive.isBoxOpen('call_logs')) {
              Hive.box<CallLog>('call_logs').add(callLogEntry);
            }
          } catch (e) {
            debugPrint('[Call] Error saving CallLog: $e');
          }
        }
      }

      _setCallState(CallState.idle);

      for (final callback in _callEndedCallbacks.values) {
        try {
          callback();
        } catch (e) {
          debugPrint('[Call] Ended callback error | $e');
        }
      }
    } finally {
      _isDisposing = false;
    }
  }

  void _cancelAllTimers() {
    _connectionTimeoutTimer?.cancel();
    _connectionTimeoutTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectDeadlineTimer?.cancel();
    _reconnectDeadlineTimer = null;
    _durationTimer?.cancel();
    _durationTimer = null;
    _reconnectGrace.cancel();

    // Release any pending ICE gathering wait so stopCall doesn't hang.
    if (_iceGatheringCompleter != null &&
        !_iceGatheringCompleter!.isCompleted) {
      _iceGatheringCompleter!.complete();
    }
    _iceGatheringCompleter = null;
  }

  Future<void> dispose() async {
    await stopCall();

    final local = _localRenderer;
    _localRenderer = null;
    final remote = _remoteRenderer;
    _remoteRenderer = null;
    try {
      await local?.dispose();
    } catch (e) {
      debugPrint('[Call] Local renderer dispose failed | $e');
    }
    try {
      await remote?.dispose();
    } catch (e) {
      debugPrint('[Call] Remote renderer dispose failed | $e');
    }

    cleanupAllCallbacks();
  }
}
