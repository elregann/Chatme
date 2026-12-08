import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';
import '../widgets/call_control_bar.dart';

/// The five-button capsule used by a video call.
///
/// It is deliberately separate from [CallControlBar]: the voice capsule stays
/// exactly as it is, while this one sizes its buttons down so all five fit on
/// a narrow phone without wrapping.
class VideoCallControlBar extends StatelessWidget {
  static const int buttonCount = 5;

  static const Key capsuleKey = ValueKey('video-call-capsule');
  static const Key cameraKey = ValueKey('video-call-camera');
  static const Key muteKey = ValueKey('video-call-mute');
  static const Key speakerKey = ValueKey('video-call-speaker');
  static const Key switchKey = ValueKey('video-call-switch');
  static const Key acceptKey = ValueKey('video-call-accept');
  static const Key hangupKey = ValueKey('video-call-hangup');

  final bool showAccept;
  final bool isCameraOn;
  final bool isMuted;
  final bool isSpeakerOn;
  final VoidCallback onCamera;
  final VoidCallback onMute;
  final VoidCallback onSpeaker;
  final VoidCallback onSwitchCamera;
  final VoidCallback onAccept;
  final VoidCallback onHangup;

  const VideoCallControlBar({
    super.key,
    required this.showAccept,
    required this.isCameraOn,
    required this.isMuted,
    required this.isSpeakerOn,
    required this.onCamera,
    required this.onMute,
    required this.onSpeaker,
    required this.onSwitchCamera,
    required this.onAccept,
    required this.onHangup,
  });

  /// Size of one circular button for a given capsule width.
  ///
  /// The capsule keeps a 4dp edge and a gap of 16% of the button size, which
  /// is the tightest spacing that still looks like WhatsApp on small phones.
  static double buttonSizeFor(double maxWidth) {
    final size = (maxWidth - 8) / (buttonCount + 0.16 * (buttonCount - 1));
    return size.clamp(40.0, 56.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = buttonSizeFor(constraints.maxWidth);
        final gap = size * 0.16;
        const edge = 4.0;
        final width = edge * 2 + size * buttonCount + gap * (buttonCount - 1);

        Widget button({
          required Key key,
          required IconData icon,
          required VoidCallback onTap,
          bool isActive = false,
          Color? activeIconColor,
          Color? color,
          bool isHangup = false,
        }) {
          return CallControlButton(
            key: key,
            icon: icon,
            isActive: isActive,
            activeIconColor: activeIconColor,
            color: color,
            isHangup: isHangup,
            onTap: onTap,
            isDark: true,
            size: size,
          );
        }

        return AnimatedContainer(
          key: capsuleKey,
          duration: const Duration(milliseconds: 250),
          curve: Curves.fastOutSlowIn,
          width: width,
          height: size + edge * 2,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular((size + edge * 2) / 2),
            color: ChatmeColors.callControlSurface,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular((size + edge * 2) / 2),
            border: Border.all(
              color: ChatmeColors.callControlBorder,
              width: CallControlBar.borderWidth,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: edge, vertical: edge),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              button(
                key: cameraKey,
                icon: isCameraOn ? Icons.videocam : Icons.videocam_off,
                isActive: !isCameraOn,
                activeIconColor: ChatmeColors.callControlMuteIconOnActive,
                onTap: onCamera,
              ),
              SizedBox(width: gap),
              button(
                key: muteKey,
                icon: isMuted ? Icons.mic_off : Icons.mic,
                isActive: isMuted,
                activeIconColor: ChatmeColors.callControlMuteIconOnActive,
                onTap: onMute,
              ),
              SizedBox(width: gap),
              button(
                key: speakerKey,
                icon: isSpeakerOn ? Icons.volume_up : Icons.volume_down,
                isActive: isSpeakerOn,
                onTap: onSpeaker,
              ),
              SizedBox(width: gap),
              if (showAccept)
                button(
                  key: acceptKey,
                  icon: Icons.call,
                  color: ChatmeColors.callAccept,
                  onTap: onAccept,
                )
              else
                button(
                  key: switchKey,
                  icon: Icons.flip_camera_ios,
                  onTap: onSwitchCamera,
                ),
              SizedBox(width: gap),
              button(
                key: hangupKey,
                icon: Icons.call_end,
                isHangup: true,
                onTap: onHangup,
              ),
            ],
          ),
        );
      },
    );
  }
}
