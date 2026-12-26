// video_call_quality_page.dart

import 'package:flutter/material.dart';

import '../../calls/call_video_quality.dart';
import '../../core/theme/chatme_card.dart';
import '../../core/theme/chatme_colors.dart';
import '../../services/app_settings.dart';
import '../../services/chatme_toast.dart';

/// Lets the user pick how large the outgoing video is during a call.
class VideoCallQualityPage extends StatefulWidget {
  const VideoCallQualityPage({super.key});

  @override
  State<VideoCallQualityPage> createState() => _VideoCallQualityPageState();
}

class _VideoCallQualityPageState extends State<VideoCallQualityPage> {
  late CallVideoQuality _selected;

  @override
  void initState() {
    super.initState();
    _selected = AppSettings.instance.videoCallQuality;
  }

  Future<void> _select(CallVideoQuality quality) async {
    if (quality == _selected) return;

    final previous = _selected;
    setState(() => _selected = quality);
    try {
      await AppSettings.instance.setVideoCallQuality(quality);
    } catch (e) {
      // A failed write must not leave the check mark on a value that will not
      // be used by the next call.
      if (!mounted) return;
      setState(() => _selected = previous);
      ChatmeToast.show('Could not save video quality.');
      debugPrint('[Profile] Save video quality failed | $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    const bgColor = ChatmeColors.backgroundPrimary;
    const cardColor = ChatmeColors.surfaceMenu;
    const borderColor = ChatmeColors.borderSubtle;
    const textPrimary = ChatmeColors.textPrimary;
    const textSecondary = ChatmeColors.textSecondary;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: const Text(
          'Video quality',
          style: TextStyle(
              fontWeight: FontWeight.w500, fontSize: 16, color: textPrimary),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded,
              color: textPrimary, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Choose the size of the video you send during calls. A bigger video looks sharper but uses more data and battery.',
            style: TextStyle(fontSize: 12, height: 1.35, color: textSecondary),
          ),
          const SizedBox(height: 20),
          const Text(
            'VIDEO QUALITY',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: textSecondary),
          ),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            color: cardColor,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ChatmeCard.radius),
              side: const BorderSide(color: borderColor, width: 0.5),
            ),
            child: Column(
              children: [
                for (var i = 0; i < CallVideoQuality.values.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 0.5,
                      thickness: 0.5,
                      color: borderColor,
                      indent: 16,
                    ),
                  _QualityTile(
                    quality: CallVideoQuality.values[i],
                    selected: _selected == CallVideoQuality.values[i],
                    onTap: () => _select(CallVideoQuality.values[i]),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'The new size is used from your next video call. Voice calls are never affected.',
            style: TextStyle(fontSize: 12, height: 1.35, color: textSecondary),
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({
    required this.quality,
    required this.selected,
    required this.onTap,
  });

  final CallVideoQuality quality;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const textPrimary = ChatmeColors.textPrimary;
    const textSecondary = ChatmeColors.textSecondary;
    final accent =
        selected ? ChatmeColors.accentPrimary : ChatmeColors.textMuted;

    return ListTile(
      onTap: onTap,
      selected: selected,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      title: Row(
        children: [
          Text(
            quality.label,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w500, color: textPrimary),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${quality.width}x${quality.height} · ${quality.frameRate} fps',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: textSecondary),
            ),
          ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          quality.description,
          style: const TextStyle(fontSize: 12, color: textSecondary),
        ),
      ),
      trailing: Icon(
        selected ? Icons.check_circle_rounded : Icons.circle_outlined,
        color: accent,
        size: 20,
      ),
    );
  }
}
