// call_overlay.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'call_manager.dart';
import 'calls/call_signal_media.dart';
import 'core/theme/chatme_colors.dart';
import 'core/utils/call_status_text.dart';
import 'core/utils/duration_utils.dart';
import 'call.dart';

/// Ends the floating call bar session as an explicit user action.
Future<void> endCallFromOverlay(dynamic relay, CallManager manager) async {
  // The media type is the one recorded for the call on screen, so ending a
  // ringing video call from this bar still sends a video cancel.
  relay.sendCallSignal(
    manager.activePeerPubkey ?? '',
    hangupSignal(manager.mediaType),
  );
  await manager.stopCall(sendHangupSignal: false, byUser: true);
}

class CallFloatingBar extends StatefulWidget {
  final dynamic relay;

  const CallFloatingBar({super.key, required this.relay});

  /// Compact mute button colors, matching the full call screen.
  static ({Color surface, Color icon}) muteColors({required bool isMuted}) {
    return isMuted
        ? (
            surface: ChatmeColors.callControlSurfaceActiveSolid,
            icon: ChatmeColors.callControlMuteIconOnActive,
          )
        : (
            surface: ChatmeColors.callControlSurface,
            icon: ChatmeColors.callControlIcon,
          );
  }

  @override
  State<CallFloatingBar> createState() => _CallFloatingBarState();
}

class _CallFloatingBarState extends State<CallFloatingBar> {
  Timer? _ticker;
  CallState _callState = CallState.idle;

  @override
  void initState() {
    super.initState();
    _callState = CallManager.instance.callState;
    CallManager.instance.callStateNotifier.addListener(_onCallStateChanged);
    _syncTicker();
  }

  void _onCallStateChanged() {
    final state = CallManager.instance.callState;
    if (state == _callState) return;
    _callState = state;
    _syncTicker();
    if (mounted) setState(() {});
  }

  /// Only the active state needs a per-second rebuild (for the duration).
  /// Connecting/ringing states used to rebuild once per second for nothing.
  void _syncTicker() {
    if (_callState == CallState.active) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    CallManager.instance.callStateNotifier.removeListener(_onCallStateChanged);
    _ticker?.cancel();
    super.dispose();
  }

  String? _getStatusText(CallManager manager) {
    if (manager.callState == CallState.active) {
      return DurationUtils.formatClock(manager.currentDuration);
    }
    return callStatusText(
      state: manager.callState,
      direction: manager.currentCallDirection,
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = CallManager.instance;
    final muteColors = CallFloatingBar.muteColors(isMuted: manager.isMuted);

    return GestureDetector(
      onTap: () {
        final String peerPubkey = manager.activePeerPubkey ?? '';
        if (peerPubkey.isEmpty) return;
        CallScreenNavigator.showCallScreen(
          context: context,
          peerName: manager.activePeerName ?? 'Unknown',
          peerPubkey: peerPubkey,
          isIncoming: manager.currentCallDirection == CallType.incoming,
          relay: widget.relay,
          peerColor: manager.activePeerColor ?? ChatmeColors.accentStrong,
          mediaType: manager.mediaType,
        );
      },
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: ChatmeColors.floatingBarBackground,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: ChatmeColors.borderSubtle, width: 0.5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              GestureDetector(
                onTap: () {
                  manager.toggleMute();
                  setState(() {});
                },
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: muteColors.surface,
                  ),
                  child: Icon(
                    manager.isMuted ? Icons.mic_off : Icons.mic,
                    color: muteColors.icon,
                    size: 16,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (manager.isVideoCall) ...[
                          const Icon(
                            Icons.videocam,
                            size: 14,
                            color: ChatmeColors.textSecondary,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            manager.activePeerName ?? 'Unknown',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ChatmeColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _getStatusText(manager) ?? '',
                      style: const TextStyle(
                        fontSize: 11,
                        color: ChatmeColors.textMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () => endCallFromOverlay(widget.relay, manager),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: ChatmeColors.callEnd,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.call_end,
                    color: ChatmeColors.textPrimary,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
