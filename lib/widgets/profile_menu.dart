// profile_menu.dart

import 'package:flutter/material.dart';

import '../core/theme/chatme_card.dart';
import '../core/theme/chatme_colors.dart';

/// A rounded card of menu rows separated by thin dividers.
class ProfileMenuCard extends StatelessWidget {
  final List<Widget> children;

  const ProfileMenuCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(const Divider(
          height: 0.5,
          thickness: 0.5,
          color: ChatmeColors.borderSubtle,
          indent: 56,
        ));
      }
      rows.add(children[i]);
    }

    return Card(
      elevation: 0,
      color: ChatmeColors.surfaceMenu,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ChatmeCard.radius),
        side: const BorderSide(color: ChatmeColors.borderSubtle, width: 0.5),
      ),
      child: Column(children: rows),
    );
  }
}

/// One menu row: icon, title, an optional value on the right, and a chevron
/// when the row can be opened.
class ProfileMenuTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;

  const ProfileMenuTile({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasValue = value != null && value!.isNotEmpty;

    return ListTile(
      leading: Icon(icon, color: ChatmeColors.textPrimary, size: 18),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: ChatmeColors.textPrimary,
        ),
      ),
      trailing: (!hasValue && onTap == null)
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasValue)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: ChatmeColors.textSecondary,
                      ),
                    ),
                  ),
                if (hasValue && onTap != null) const SizedBox(width: 4),
                if (onTap != null)
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: ChatmeColors.textSecondary,
                  ),
              ],
            ),
      onTap: onTap,
    );
  }
}
