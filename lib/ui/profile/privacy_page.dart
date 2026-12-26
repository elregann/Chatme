// privacy_page.dart

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/theme/chatme_card.dart';
import '../../core/theme/chatme_colors.dart';
import '../../services/app_settings.dart';
import '../../services/link_preview_service.dart';

/// The privacy switches of the Me tab.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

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
          'Privacy',
          style: TextStyle(
              fontWeight: FontWeight.w500, fontSize: 16, color: textPrimary),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded,
              color: textPrimary, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ValueListenableBuilder(
        valueListenable: Hive.box('settings').listenable(
          keys: const [
            'link_previews_enabled',
            'read_receipts_enabled',
            'save_to_gallery',
          ],
        ),
        builder: (context, _, __) {
          final settings = AppSettings.instance;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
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
                    SwitchListTile(
                      secondary: const Icon(Icons.link_rounded,
                          color: textPrimary, size: 18),
                      title: const Text('Link previews',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: textPrimary)),
                      subtitle: const Text(
                        'Loads the linked site to show a preview. The site can see your IP address.',
                        style: TextStyle(fontSize: 12, color: textSecondary),
                      ),
                      value: settings.linkPreviewsEnabled,
                      onChanged: (value) async {
                        await settings.setLinkPreviewsEnabled(value);
                        if (!value) await LinkPreviewService.instance.clear();
                      },
                    ),
                    const Divider(
                        height: 0.5,
                        thickness: 0.5,
                        color: borderColor,
                        indent: 56),
                    SwitchListTile(
                      secondary: const Icon(Icons.done_all_rounded,
                          color: textPrimary, size: 18),
                      title: const Text('Read receipts',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: textPrimary)),
                      subtitle: const Text(
                        "When off, you won't send or see blue ticks.",
                        style: TextStyle(fontSize: 12, color: textSecondary),
                      ),
                      value: settings.readReceiptsEnabled,
                      onChanged: (value) =>
                          settings.setReadReceiptsEnabled(value),
                    ),
                    const Divider(
                        height: 0.5,
                        thickness: 0.5,
                        color: borderColor,
                        indent: 56),
                    SwitchListTile(
                      secondary: const Icon(Icons.photo_library_outlined,
                          color: textPrimary, size: 18),
                      title: const Text('Save to Gallery',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: textPrimary)),
                      subtitle: const Text(
                        'Copies photos you receive to a Chatme album. Other apps with photo access can see them.',
                        style: TextStyle(fontSize: 12, color: textSecondary),
                      ),
                      value: settings.saveToGalleryEnabled,
                      onChanged: (value) =>
                          settings.setSaveToGalleryEnabled(value),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
