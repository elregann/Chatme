import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';

/// Thin Chatme border with a faint top light and a very thin inner highlight
/// for floating surfaces.
///
/// The edge is painted behind [child] and ignores pointers, so taps, ripples
/// and sizes are unchanged. The fill color and shadow stay with the caller.
class ChatmeGlassEdge extends StatelessWidget {
  static const double hairlineWidth = 0.4;
  static const double highlightHeight = 0.6;
  static const ValueKey<String> rimKey = ValueKey('chatme-glass-edge-rim');

  final BorderRadius borderRadius;
  final Widget child;

  const ChatmeGlassEdge({
    super.key,
    required this.borderRadius,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                key: rimKey,
                painter: _GlassEdgePainter(borderRadius),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _GlassEdgePainter extends CustomPainter {
  final BorderRadius borderRadius;

  const _GlassEdgePainter(this.borderRadius);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final rrect = borderRadius.toRRect(bounds);

    canvas.drawRRect(
      rrect.deflate(ChatmeGlassEdge.hairlineWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ChatmeGlassEdge.hairlineWidth
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ChatmeColors.glassEdgeTop,
            ChatmeColors.glassEdgeBottom,
          ],
        ).createShader(bounds),
    );

    final inner = rrect.deflate(ChatmeGlassEdge.hairlineWidth);
    final highlight = Path.combine(
      PathOperation.difference,
      Path()..addRRect(inner),
      Path()..addRRect(inner.shift(const Offset(0, ChatmeGlassEdge.highlightHeight))),
    );
    canvas.drawPath(
      highlight,
      Paint()
        ..style = PaintingStyle.fill
        ..color = ChatmeColors.glassHighlight,
    );
  }

  @override
  bool shouldRepaint(_GlassEdgePainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius;
}
