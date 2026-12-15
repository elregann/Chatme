// chatme_bottom_sheet_shell.dart

import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';

/// Standard Chatme bottom sheet container.
class ChatmeSheetShell extends StatelessWidget {
  final double? height;
  final BoxConstraints? constraints;
  final Widget child;

  const ChatmeSheetShell({
    super.key,
    this.height,
    this.constraints,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      constraints: constraints,
      decoration: BoxDecoration(
        color: ChatmeColors.surfaceBase,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: ChatmeColors.borderSubtle,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 24,
            offset: Offset(0, -6),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Drag handle shown at the top of a sheet.
class ChatmeSheetHandle extends StatelessWidget {
  const ChatmeSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 10, bottom: 8),
        width: 38,
        height: 4,
        decoration: BoxDecoration(
          color: ChatmeColors.textMuted.withAlpha(80),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Standard close button for a sheet header.
class ChatmeSheetCloseButton extends StatelessWidget {
  final VoidCallback onTap;

  const ChatmeSheetCloseButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: ChatmeColors.surfaceRaised,
          shape: BoxShape.circle,
          border: Border.all(
            color: ChatmeColors.borderSubtle,
            width: 0.5,
          ),
        ),
        child: const Icon(
          Icons.close_rounded,
          size: 18,
          color: ChatmeColors.textSecondary,
        ),
      ),
    );
  }
}
