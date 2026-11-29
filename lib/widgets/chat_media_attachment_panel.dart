// chat_media_attachment_panel.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme/chatme_colors.dart';
import '../services/recent_media.dart';

/// Inline composer panel: a camera tile followed by the newest gallery media.
/// Thumbnails are resolved in the background, so opening the panel is instant.
class ChatMediaAttachmentPanel extends StatefulWidget {
  const ChatMediaAttachmentPanel({
    super.key,
    required this.items,
    required this.expectedCount,
    required this.onExpand,
    this.onCollapse,
    required this.onCamera,
    required this.onGallery,
    required this.onMedia,
    this.onLoadMore,
    this.bottomInset = 0,
    this.expanded = false,
    this.sheetProgress = 1.0,
    this.scrollController,
  });

  static const panelKey = Key('chat_media_attachment_panel');
  static const handleKey = Key('chat_media_attachment_handle');
  static const cameraTileKey = Key('chat_media_attachment_camera');
  static const galleryTileKey = Key('chat_media_attachment_gallery');

  static Key placeholderKey(int slot) => ValueKey('chat_media_attachment_placeholder_$slot');

  static Key mediaKey(String id) => ValueKey('chat_media_attachment_$id');

  final ValueNotifier<List<RecentMediaItem>> items;
  final ValueListenable<int> expectedCount;
  final VoidCallback onExpand;
  final VoidCallback? onCollapse;
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  final VoidCallback? onLoadMore;
  final ValueChanged<RecentMediaItem> onMedia;
  final double bottomInset;
  final bool expanded;
  final double sheetProgress;
  final ScrollController? scrollController;

  @override
  State<ChatMediaAttachmentPanel> createState() => _ChatMediaAttachmentPanelState();
}

class _ChatMediaAttachmentPanelState extends State<ChatMediaAttachmentPanel> {
  final Set<String> _pending = <String>{};
  final Set<String> _failed = <String>{};
  bool _didRequestExpand = false;
  double? _handleDragStartY;
  bool _didRequestCollapse = false;
  int? _closePointerId;
  double _closePointerStartY = 0.0;

  @override
  void initState() {
    super.initState();
    widget.items.addListener(_resolveThumbnails);
    widget.expectedCount.addListener(_resolveThumbnails);
    _resolveThumbnails();
  }

  @override
  void dispose() {
    widget.items.removeListener(_resolveThumbnails);
    widget.expectedCount.removeListener(_resolveThumbnails);
    super.dispose();
  }

  void _resolveThumbnails() {
    final items = List<RecentMediaItem>.from(widget.items.value);

    for (final item in items) {
      if (item.thumbnail != null ||
          item.loadThumbnail == null ||
          _pending.contains(item.id) ||
          _failed.contains(item.id)) {
        continue;
      }

      _pending.add(item.id);
      item.loadThumbnail!().then((bytes) {
        _pending.remove(item.id);
        if (!mounted) return;

        final current = List<RecentMediaItem>.from(widget.items.value);
        final index = current.indexWhere((candidate) => candidate.id == item.id);
        if (index < 0) return;
        current[index] = current[index].copyWithThumbnail(bytes);
        widget.items.value = current;
      }).catchError((Object _) {
        _pending.remove(item.id);
        _failed.add(item.id);
      });
    }
  }

  void _startHandleDrag(DragStartDetails details) {
    if (_didRequestCollapse) return;
    _handleDragStartY = details.globalPosition.dy;
  }

  void _updateHandleDrag(DragUpdateDetails details) {
    final start = _handleDragStartY;
    if (start == null || _didRequestCollapse) return;
    if (details.globalPosition.dy - start < 40) return;
    _didRequestCollapse = true;
    _handleDragStartY = null;
    widget.onCollapse?.call();
  }

  void _endHandleDrag(DragEndDetails _) {
    _handleDragStartY = null;
  }

  void _startClosePointer(PointerDownEvent event) {
    if (!widget.expanded || _didRequestCollapse) return;
    _closePointerId = event.pointer;
    _closePointerStartY = event.localPosition.dy;
  }

  void _updateClosePointer(PointerMoveEvent event) {
    if (!widget.expanded || _didRequestCollapse) return;
    if (_closePointerId != event.pointer) return;
    final controller = widget.scrollController;
    if (controller != null &&
        controller.hasClients &&
        controller.offset > 0.5) {
      return;
    }
    if (event.localPosition.dy - _closePointerStartY < 48) return;
    _didRequestCollapse = true;
    _closePointerId = null;
    widget.onCollapse?.call();
  }

  void _endClosePointer(PointerUpEvent event) {
    if (_closePointerId == event.pointer) _closePointerId = null;
  }

  void _cancelClosePointer(PointerCancelEvent event) {
    if (_closePointerId == event.pointer) _closePointerId = null;
  }

  bool _handleScroll(ScrollNotification notification) {
    if (widget.expanded &&
        notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter < 240) {
      widget.onLoadMore?.call();
    }
    if (_didRequestExpand || widget.expanded) return false;
    if (notification is ScrollUpdateNotification) {
      final drag = notification.dragDetails;
      if (drag != null && drag.delta.dy < 0) {
        _didRequestExpand = true;
        widget.onExpand();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[widget.items, widget.expectedCount]),
      builder: (context, _) {
        final items = widget.items.value;
        final expected = widget.expectedCount.value < 0 ? 0 : widget.expectedCount.value;

        const border = BorderRadius.vertical(top: Radius.circular(20));

        return Container(
          key: ChatMediaAttachmentPanel.panelKey,
          decoration: BoxDecoration(
            color: ChatmeColors.surfaceRaised,
            borderRadius: border,
            boxShadow: widget.expanded && widget.sheetProgress > 0
                ? [
                    BoxShadow(
                      color: const Color(0x66000000)
                          .withAlpha((0x66 * widget.sheetProgress).round()),
                      blurRadius: 18,
                      offset: const Offset(0, -6),
                    ),
                  ]
                : null,
          ),
          child: ClipRRect(
            borderRadius: border,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: _startHandleDrag,
                  onVerticalDragUpdate: _updateHandleDrag,
                  onVerticalDragEnd: _endHandleDrag,
                  child: Center(
                    child: Container(
                      key: ChatMediaAttachmentPanel.handleKey,
                      margin: const EdgeInsets.only(top: 10, bottom: 8),
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: ChatmeColors.textMuted.withAlpha(80),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _handleScroll,
                    child: Listener(
                      onPointerDown: _startClosePointer,
                      onPointerMove: _updateClosePointer,
                      onPointerUp: _endClosePointer,
                      onPointerCancel: _cancelClosePointer,
                      child: GridView.builder(
                        controller: widget.scrollController,
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                        physics: const ClampingScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 1,
                        ),
                        itemCount: expected + 2,
                        itemBuilder: (context, index) {
                          if (index == 0) return _buildCameraTile();
                          if (index == 1) return _buildGalleryTile();
                          final slot = index - 2;
                          final item = slot < items.length ? items[slot] : null;
                          if (item == null || item.thumbnail == null) {
                            return _buildPlaceholder(slot);
                          }
                          return _buildMediaTile(item);
                        },
                      ),
                    ),
                  ),
                ),
                SizedBox(height: widget.bottomInset),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCameraTile() {
    return Semantics(
      button: true,
      label: 'Camera',
      child: InkWell(
        key: ChatMediaAttachmentPanel.cameraTileKey,
        onTap: widget.onCamera,
        child: Container(
          decoration: BoxDecoration(
            color: ChatmeColors.surfaceRaised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ChatmeColors.borderSubtle, width: 0.5),
          ),
          child: const Icon(
            Icons.photo_camera_outlined,
            size: 30,
            color: ChatmeColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildGalleryTile() {
    return Semantics(
      button: true,
      label: 'Gallery',
      child: InkWell(
        key: ChatMediaAttachmentPanel.galleryTileKey,
        onTap: widget.onGallery,
        child: Container(
          decoration: BoxDecoration(
            color: ChatmeColors.surfaceRaised,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ChatmeColors.borderSubtle, width: 0.5),
          ),
          child: const Icon(
            Icons.photo_library_outlined,
            size: 30,
            color: ChatmeColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholder(int slot) {
    return Semantics(
      label: 'Loading media',
      child: Container(
        key: ChatMediaAttachmentPanel.placeholderKey(slot),
        decoration: BoxDecoration(
          color: ChatmeColors.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ChatmeColors.borderSubtle, width: 0.5),
        ),
        child: Center(
          child: Icon(
            Icons.photo_outlined,
            size: 22,
            color: ChatmeColors.textMuted.withAlpha(120),
          ),
        ),
      ),
    );
  }

  Widget _buildMediaTile(RecentMediaItem item) {
    return Semantics(
      button: true,
      label: item.isVideo ? 'Video' : 'Photo',
      child: InkWell(
        key: ChatMediaAttachmentPanel.mediaKey(item.id),
        onTap: () => widget.onMedia(item),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                item.thumbnail!,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
              ),
              if (item.isVideo)
                const Positioned(
                  right: 6,
                  bottom: 6,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
