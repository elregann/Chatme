import 'package:flutter/material.dart';

/// Lays out a chat list and its composer on top of each other.
///
/// The list is given the full height, so its content can scroll underneath the
/// composer. The composer stays pinned to the bottom edge. [builder] receives
/// the measured height of the composer, which the list uses as bottom padding
/// so the newest message never hides behind the composer.
///
/// The composer height is measured after layout and only updates when it
/// actually changes (keyboard, panels, reply preview, multiline input). The
/// rest of the screen is not rebuilt by that measurement.
typedef ChatComposerLayoutBuilder = Widget Function(
  BuildContext context,
  double composerHeight,
);

class ChatComposerLayout extends StatefulWidget {
  const ChatComposerLayout({
    super.key,
    required this.builder,
    required this.composer,
  });

  /// Builds the list/content area. [composerHeight] is the height of the
  /// composer dock at the bottom of the available space.
  final ChatComposerLayoutBuilder builder;

  /// The composer dock, including any space it reserves for the keyboard or
  /// for the emoji/attachment panel.
  final Widget composer;

  @override
  State<ChatComposerLayout> createState() => _ChatComposerLayoutState();
}

class _ChatComposerLayoutState extends State<ChatComposerLayout> {
  final GlobalKey _composerKey =
      GlobalKey(debugLabel: 'chat-composer-layout-composer');
  final ValueNotifier<double> _composerHeight = ValueNotifier<double>(0);
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void dispose() {
    _composerHeight.dispose();
    super.dispose();
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final renderObject = _composerKey.currentContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) {
        _scheduleMeasure();
        return;
      }
      final double height = renderObject.size.height;
      if ((height - _composerHeight.value).abs() > 0.5) {
        _composerHeight.value = height;
      }
    });
  }

  bool _handleSizeChanged(SizeChangedLayoutNotification notification) {
    _scheduleMeasure();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _composerHeight,
          builder: (context, composerHeight, _) =>
              widget.builder(context, composerHeight),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: _handleSizeChanged,
            child: SizeChangedLayoutNotifier(
              child: Listener(
                key: _composerKey,
                // The visual gaps around the floating pill are still part of
                // the composer dock. Swallow taps there instead of letting
                // them reach the message list underneath.
                behavior: HitTestBehavior.opaque,
                child: widget.composer,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
