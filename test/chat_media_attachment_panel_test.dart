import 'dart:convert';

import 'package:chatme/core/theme/chatme_colors.dart';
import 'package:chatme/services/recent_media.dart';
import 'package:chatme/widgets/chat_media_attachment_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List _thumbnail = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l1sAAAAASUVORK5CYII=',
);

RecentMediaItem _item(String id, {bool isVideo = false}) {
  return RecentMediaItem(
    id: id,
    isVideo: isVideo,
    mimeType: isVideo ? 'video/mp4' : 'image/jpeg',
    thumbnail: _thumbnail,
    loadBytes: () async => Uint8List.fromList(const [1, 2, 3]),
    loadPath: () async => '/media/$id',
  );
}

Widget _host({
  required ValueNotifier<List<RecentMediaItem>> items,
  required ValueListenable<int> expectedCount,
  required double height,
  required VoidCallback onExpand,
  VoidCallback? onCollapse,
  required VoidCallback onCamera,
  VoidCallback? onGallery,
  VoidCallback? onLoadMore,
  required ValueChanged<RecentMediaItem> onMedia,
  bool expanded = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          height: height,
          child: ChatMediaAttachmentPanel(
            items: items,
            expectedCount: expectedCount,
            onExpand: onExpand,
            onCollapse: onCollapse,
            onCamera: onCamera,
            onGallery: onGallery ?? () {},
            onLoadMore: onLoadMore,
            onMedia: onMedia,
            expanded: expanded,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows camera tile and placeholders before thumbnails arrive', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(const <RecentMediaItem>[]);
    final expectedCount = ValueNotifier<int>(6);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(ChatMediaAttachmentPanel.cameraTileKey), findsOneWidget);
    expect(find.byKey(ChatMediaAttachmentPanel.placeholderKey(0)), findsOneWidget);
    expect(find.byKey(ChatMediaAttachmentPanel.mediaKey('one')), findsNothing);
  });

  testWidgets('fills thumbnails into placeholders when they arrive', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(const <RecentMediaItem>[]);
    final expectedCount = ValueNotifier<int>(2);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 560,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(ChatMediaAttachmentPanel.placeholderKey(0)), findsOneWidget);

    items.value = <RecentMediaItem>[_item('one')];
    await tester.pumpAndSettle();

    expect(find.byKey(ChatMediaAttachmentPanel.mediaKey('one')), findsOneWidget);
    expect(find.byKey(ChatMediaAttachmentPanel.placeholderKey(1)), findsOneWidget);
  });

  testWidgets('shows the camera tile before recent media in a four column grid', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
      _item('two', isVideo: true),
    ]);
    final expectedCount = ValueNotifier<int>(2);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    final camera = tester.getCenter(find.byKey(ChatMediaAttachmentPanel.cameraTileKey));
    final firstMedia = tester.getCenter(find.byKey(ChatMediaAttachmentPanel.mediaKey('one')));
    expect(camera.dx, lessThan(firstMedia.dx));
    expect(camera.dy, lessThanOrEqualTo(firstMedia.dy));

    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 4);
  });

  testWidgets('shows a gallery tile between the camera and recent media', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
    ]);
    final expectedCount = ValueNotifier<int>(1);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    final camera = tester.getCenter(find.byKey(ChatMediaAttachmentPanel.cameraTileKey));
    final gallery = tester.getCenter(find.byKey(ChatMediaAttachmentPanel.galleryTileKey));
    final firstMedia = tester.getCenter(find.byKey(ChatMediaAttachmentPanel.mediaKey('one')));
    expect(gallery.dx, greaterThan(camera.dx));
    expect(firstMedia.dx, greaterThan(gallery.dx));
    expect(gallery.dy, closeTo(camera.dy, 1));
    expect(firstMedia.dy, closeTo(camera.dy, 1));
  });

  testWidgets('tapping the gallery tile reports the gallery action', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(const <RecentMediaItem>[]);
    final expectedCount = ValueNotifier<int>(0);
    var galleryTapped = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onGallery: () => galleryTapped++,
      onMedia: (_) {},
    ));
    await tester.tap(find.byKey(ChatMediaAttachmentPanel.galleryTileKey));
    await tester.pumpAndSettle();

    expect(galleryTapped, 1);
  });

  testWidgets('requests more media near the end of the expanded grid', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(
      List<RecentMediaItem>.generate(24, (index) => _item('media-$index')),
    );
    final expectedCount = ValueNotifier<int>(24);
    var loadMoreCalls = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 500,
      onExpand: () {},
      onCamera: () {},
      onLoadMore: () => loadMoreCalls++,
      onMedia: (_) {},
      expanded: true,
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(GridView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();

    expect(loadMoreCalls, greaterThan(0));
  });

  testWidgets('shows the drag handle in compact mode and no action buttons', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[_item('one')]);
    final expectedCount = ValueNotifier<int>(1);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(ChatMediaAttachmentPanel.handleKey), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('uses the emoji button background in compact mode', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
    ]);
    final expectedCount = ValueNotifier<int>(1);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    final panel = tester.widget<Container>(find.byKey(ChatMediaAttachmentPanel.panelKey));
    final decoration = panel.decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceRaised);
    expect(decoration.borderRadius, const BorderRadius.vertical(top: Radius.circular(20)));
    expect(decoration.border, isNull);
    expect(decoration.boxShadow, isNull);
  });

  testWidgets('shows rounded top corners when expanded', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
    ]);
    final expectedCount = ValueNotifier<int>(1);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 500,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
      expanded: true,
    ));
    await tester.pumpAndSettle();

    final panel = tester.widget<Container>(find.byKey(ChatMediaAttachmentPanel.panelKey));
    final decoration = panel.decoration! as BoxDecoration;
    expect(decoration.color, ChatmeColors.surfaceRaised);
    expect(decoration.borderRadius, const BorderRadius.vertical(top: Radius.circular(20)));
    expect(decoration.boxShadow, isNotEmpty);
    expect(find.byKey(ChatMediaAttachmentPanel.handleKey), findsOneWidget);
  });

  testWidgets('the first upward scroll asks the dock to expand', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(
      List<RecentMediaItem>.generate(24, (index) => _item('media-$index')),
    );
    final expectedCount = ValueNotifier<int>(24);
    var expandCalls = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () => expandCalls++,
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(GridView).first, const Offset(0, -140));
    await tester.pumpAndSettle();

    expect(expandCalls, greaterThan(0));
  });

  testWidgets('dragging the handle down asks the dock to collapse', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
    ]);
    final expectedCount = ValueNotifier<int>(1);
    var collapseCalls = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 500,
      onExpand: () {},
      onCollapse: () => collapseCalls++,
      onCamera: () {},
      onMedia: (_) {},
      expanded: true,
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(ChatMediaAttachmentPanel.handleKey), const Offset(0, 80));
    await tester.pumpAndSettle();

    expect(collapseCalls, 1);
  });

  testWidgets('swiping down the grid asks the dock to collapse', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(
      List<RecentMediaItem>.generate(24, (index) => _item('media-$index')),
    );
    final expectedCount = ValueNotifier<int>(24);
    var collapseCalls = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 500,
      onExpand: () {},
      onCollapse: () => collapseCalls++,
      onCamera: () {},
      onMedia: (_) {},
      expanded: true,
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(GridView).first, const Offset(0, 80));
    await tester.pumpAndSettle();

    expect(collapseCalls, 1);
  });

  testWidgets('scrolling past the top does not close the panel', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(
      List<RecentMediaItem>.generate(24, (index) => _item('media-$index')),
    );
    final expectedCount = ValueNotifier<int>(24);
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () {},
      onMedia: (_) {},
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(GridView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(GridView).first, const Offset(0, 300));
    await tester.pumpAndSettle();

    expect(find.byType(ChatMediaAttachmentPanel), findsOneWidget);
  });

  testWidgets('tapping the camera tile reports the camera action', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(const <RecentMediaItem>[]);
    final expectedCount = ValueNotifier<int>(0);
    var cameraTapped = 0;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 260,
      onExpand: () {},
      onCamera: () => cameraTapped++,
      onMedia: (_) {},
    ));
    await tester.tap(find.byKey(ChatMediaAttachmentPanel.cameraTileKey));
    await tester.pumpAndSettle();

    expect(cameraTapped, 1);
  });

  testWidgets('tapping a recent media tile reports the selected item', (tester) async {
    final items = ValueNotifier<List<RecentMediaItem>>(<RecentMediaItem>[
      _item('one'),
      _item('two'),
    ]);
    final expectedCount = ValueNotifier<int>(2);
    RecentMediaItem? selected;
    addTearDown(items.dispose);
    addTearDown(expectedCount.dispose);

    await tester.pumpWidget(_host(
      items: items,
      expectedCount: expectedCount,
      height: 560,
      onExpand: () {},
      onCamera: () {},
      onMedia: (item) => selected = item,
    ));
    await tester.tap(find.byKey(ChatMediaAttachmentPanel.mediaKey('two')));
    await tester.pumpAndSettle();

    expect(selected?.id, 'two');
  });
}
