import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';
import 'chatme_nav_capsule.dart';

/// A white nav icon with the same red numbered badge the Chats tab uses.
class CountBadgeIcon extends StatelessWidget {
  const CountBadgeIcon({super.key, required this.icon, required this.count});

  final IconData icon;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Badge(
      label: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(color: ChatmeColors.badgeOnDanger),
      ),
      backgroundColor: ChatmeColors.badgeDanger,
      isLabelVisible: count > 0,
      child: Icon(
        icon,
        size: ChatmeNavCapsule.iconSize,
        color: Colors.white,
      ),
    );
  }
}
